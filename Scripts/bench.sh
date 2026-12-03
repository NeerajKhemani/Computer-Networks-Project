#!/bin/bash
# bench.sh: one throughput, latency, and CPU run per call.
# usage: bash ~/bench.sh MODE LOSS RUN [ATTEMPT]
#   MODE: none | wg | udp | tcp     LOSS: 0 | 2 | 5     RUN: 1 | 2 | 3     ATTEMPT: default 1

MODE=$1; LOSS=$2; RUN=$3; ATTEMPT=${4:-1}
DUR=${DUR:-30}
OUT=${OUT:-$HOME/results}
UDP_RATE=20M
TAG=${MODE}_${LOSS}_${RUN}_a${ATTEMPT}
CSV=$OUT/results.csv

case $MODE in none|wg|udp|tcp) ;; *) echo "MODE must be none, wg, udp or tcp"; exit 1 ;; esac
mkdir -p $OUT
[ -f $CSV ] || echo "mode,loss_pct,run,attempt,status,tcp_mbps,udp_mbps,udp_loss_pct,rtt_avg_ms,cpu_busy_pct,error" > $CSV

# Only one bench.sh at a time. A second copy exits without touching the results.
exec 9> $OUT/bench.lock
flock -n 9 || { echo "Another bench.sh is running. Wait for it, or stop it with Ctrl+C in its window."; exit 1; }

STATUS=ok; ERR=""; TCP=NA; UDP=NA; ULOSS=NA; RTT=NA; BUSY=NA; MP=""

die() { STATUS=failed; ERR="$ERR; $1"; exit 1; }

# Runs on every exit: stops background jobs, removes loss, writes the row
finish() {
  [ -n "$MP" ] && kill $MP 2>/dev/null
  sudo pkill -9 -x iperf3 2>/dev/null
  sudo ip netns exec rinet tc qdisc del dev rinet-a root 2>/dev/null
  sudo ip netns exec rinet tc qdisc del dev rinet-b root 2>/dev/null
  ERR=$(echo "$ERR" | sed 's/^; //; s/,/;/g')
  if [ "$STATUS" = ok ]; then
    for v in "$TCP" "$UDP" "$ULOSS" "$RTT" "$BUSY"; do [ "$v" = NA ] && STATUS=partial; done
  fi
  ROW="$MODE,$LOSS,$RUN,$ATTEMPT,$STATUS,$TCP,$UDP,$ULOSS,$RTT,$BUSY,$ERR"
  echo "$ROW" >> $CSV
  echo "WROTE: $ROW"
}
trap finish EXIT
trap 'STATUS=failed; ERR="$ERR; interrupted"; exit 130' INT TERM

# Reads one value from an iperf3 JSON file. Prints the value, or ERR:<message>
parse() {
python3 - "$1" "$2" << 'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    if 'error' in d:
        print('ERR:' + str(d['error']).replace(',', ';').replace('\n', ' ')); sys.exit(0)
    print(eval(sys.argv[2], {'d': d}))
except Exception as e:
    print('ERR:' + str(e).replace(',', ';').replace('\n', ' '))
PY
}

if [ $MODE = none ]; then SRC=gwA; SRV=gwB; DST=192.0.2.6; else SRC=hA; SRV=hB; DST=10.2.2.10; fi

# Kill every old iperf3 and start one fresh server on the receiving side
restart_server() {
  sudo pkill -9 -x iperf3 2>/dev/null; sleep 1
  sudo ip netns exec $SRV iperf3 -s -D; sleep 2
  pgrep -x iperf3 >/dev/null
}

# 1. Tunnel for this mode (tunnel.sh removes any previous tunnel first)
bash $HOME/tunnel.sh $MODE > $OUT/log-tunnel_$TAG.txt 2>&1 || die "tunnel.sh $MODE failed"

# 2. Loss on both R-INET links, applied in every mode
sudo ip netns exec rinet tc qdisc replace dev rinet-a root netem loss ${LOSS}% || die "tc rinet-a failed"
sudo ip netns exec rinet tc qdisc replace dev rinet-b root netem loss ${LOSS}% || die "tc rinet-b failed"

# 3. TCP test on a fresh server, with CPU sampled during the test
restart_server || die "iperf3 server did not start on $SRV"
mpstat 1 $((2*DUR+10)) > $OUT/cpu_$TAG.txt 2>/dev/null &
MP=$!
sudo ip netns exec $SRC timeout $((DUR+60)) iperf3 -c $DST -t $DUR -J > $OUT/tcp_$TAG.json 2>&1

# 4. UDP test on a fresh server, offered at a rate the tunnel can carry
restart_server || ERR="$ERR; udp server restart failed"
sudo ip netns exec $SRC timeout $((DUR+60)) iperf3 -c $DST -u -b $UDP_RATE -t $DUR -J > $OUT/udp_$TAG.json 2>&1
wait $MP 2>/dev/null; MP=""

# 5. Results from the JSON files. A failed test is recorded with its error.
V=$(parse $OUT/tcp_$TAG.json "round(d['end']['sum_received']['bits_per_second']/1e6,2)")
case "$V" in ERR:*) ERR="$ERR; tcp: ${V#ERR:}";; *) TCP=$V;; esac
V=$(parse $OUT/udp_$TAG.json "round(d['end']['sum']['bits_per_second']/1e6,2)")
case "$V" in ERR:*) ERR="$ERR; udp: ${V#ERR:}";; *) UDP=$V;; esac
V=$(parse $OUT/udp_$TAG.json "round(d['end']['sum']['lost_percent'],3)")
case "$V" in ERR:*) ERR="$ERR; udp loss: ${V#ERR:}";; *) ULOSS=$V;; esac

# 6. CPU, host-wide, from mpstat
BUSY=$(python3 -c "
import re
v=[float(l.split()[-1]) for l in open('$OUT/cpu_$TAG.txt') if re.match(r'^Average:\s+all',l)]
print(round(100-v[0],2) if v else 'NA')" 2>/dev/null)
[ -n "$BUSY" ] || BUSY=NA

# 7. Latency: wait for the load to drain, then 100 pings with the loss still applied
sleep 10
RTT=$(sudo ip netns exec $SRC ping -q -c 100 -i 0.2 $DST 2>/dev/null | tail -1 | awk -F'/' '{print $5}')
[ -n "$RTT" ] || { RTT=NA; ERR="$ERR; ping failed"; }

exit 0
