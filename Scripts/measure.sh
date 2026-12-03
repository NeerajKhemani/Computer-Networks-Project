#!/bin/bash
# usage: bash ~/measure.sh MODE LOSS RUN     MODE: wg | udp | tcp   LOSS: 0 | 2 | 5   RUN: 1 | 2 | 3
set -e
MODE=$1; LOSS=$2; RUN=$3
C=$HOME/captures; mkdir -p $C
TAG=${MODE}-loss${LOSS}-run${RUN}

case $MODE in
  wg)  PORT=51820; PROTO=udp; INNER=wg0 ;;
  udp) PORT=1194;  PROTO=udp; INNER=tun0 ;;
  tcp) PORT=1195;  PROTO=tcp; INNER=tun0 ;;
  *) echo "MODE must be wg, udp or tcp"; exit 1 ;;
esac

#tear down any running tunnel
bash $HOME/tunnel.sh none

#set the loss on both R-INET links before the tunnel starts
sudo ip netns exec rinet tc qdisc replace dev rinet-a root netem loss ${LOSS}%
sudo ip netns exec rinet tc qdisc replace dev rinet-b root netem loss ${LOSS}%

# handshake capture: start it, bring the tunnel up, send three pings
sudo timeout 25 ip netns exec gwA tcpdump -U -i gwA-wan -n -tt -w $C/handshake-$TAG.pcap "$PROTO port $PORT" &
sleep 1
bash $HOME/tunnel.sh $MODE
sudo ip netns exec hA ping -c 3 -i 1 10.2.2.10 || true
wait || true

# overhead captures for 64 B and 1400 B: outside (encrypted) and inside (plaintext)
for S in 64 1400; do
  sudo timeout 15 ip netns exec gwA tcpdump -U -i gwA-wan -n -tt -w $C/overhead-$TAG-$S.pcap "$PROTO and src host 192.0.2.1 and src port $PORT" &
  sudo timeout 15 ip netns exec gwA tcpdump -U -i $INNER -n -tt -w $C/inside-$TAG-$S.pcap 'icmp and icmp[icmptype] = icmp-echo' &
  sleep 1
  sudo ip netns exec hA ping -c 5 -s $S -W 2 10.2.2.10 || true
  wait || true
done

#convert to pcapng and print the first handshake packets
for f in $C/*$TAG*.pcap; do editcap -F pcapng "$f" "${f%.pcap}.pcapng"; done
echo "== $TAG: first handshake packets =="
tcpdump -r $C/handshake-$TAG.pcap -n -tt 2>/dev/null | head -6

# remove the loss so the next run starts clean
sudo ip netns exec rinet tc qdisc del dev rinet-a root 2>/dev/null || true
sudo ip netns exec rinet tc qdisc del dev rinet-b root 2>/dev/null || true
