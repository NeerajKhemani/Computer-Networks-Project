# WireGuard vs OpenVPN: Tunneling, Overhead and MTU

Course project (Computer Networks), Project 6: Remote-Access and Site-to-Site VPN with WireGuard. Team: Neeraj Khemani (24K-0548), Muhammad Ali Naqvi (24K-1004).

This repository lets another group rebuild our project, run the proof of concept (POC), and repeat every experiment in the report. Everything runs inside one Ubuntu 24.04 VM. The "machines" are Linux network namespaces joined by virtual cables, so no extra hardware is needed.

## 1. What the lab builds

``` bash
hA 10.1.1.10 -- GW-A (10.1.1.1 LAN, 192.0.2.1 WAN) -- R-INET -- GW-B (192.0.2.6 WAN, 10.2.2.1 LAN) -- hB 10.2.2.10
                                                        |
                                        RC 198.51.100.50 (remote laptop, via R-INET 198.51.100.1)
```

The full diagrams are in `Architecture-WireGuard.png` and `Architecture-OpenVPN.png`

| **Network**             | **Subnet**      | **Addresses**                              |
|-------------------------|-----------------|--------------------------------------------|
| Site A LAN              | 10.1.1.0/24     | GW-A 10.1.1.1, hA 10.1.1.10                |
| GW-A to R-INET          | 192.0.2.0/30    | GW-A 192.0.2.1, R-INET 192.0.2.2           |
| R-INET to GW-B          | 192.0.2.4/30    | R-INET 192.0.2.5, GW-B 192.0.2.6           |
| Site B LAN              | 10.2.2.0/24     | GW-B 10.2.2.1, hB 10.2.2.10                |
| Remote side             | 198.51.100.0/24 | R-INET 198.51.100.1, RC 198.51.100.50      |
| WireGuard site-to-site  | 10.99.0.0/30    | GW-A 10.99.0.1, GW-B 10.99.0.2             |
| WireGuard remote client | 10.100.0.0/24   | GW-A 10.100.0.1, RC 10.100.0.2             |
| OpenVPN tunnel          | 10.200.0.0/29   | Server 10.200.0.1, clients from 10.200.0.2 |

Ports: WireGuard UDP 51820, OpenVPN UDP 1194 or TCP 1195, iperf3 TCP/UDP 5201.

## 2. Requirements

- Ubuntu 24.04 (we used a VirtualBox VM with 4 CPUs and 6 GB RAM). Root access through `sudo`.
- Kernel modules `wireguard` and `sch_netem`.
- Packages:

``` bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y wireguard-tools openvpn easy-rsa iperf3 iproute2 iputils-ping \
  traceroute tcpdump iptables sysstat python3 wireshark-common tshark
```

Check the kernel support. Both lines must print OK:

``` bash
sudo modprobe wireguard && echo "WireGuard OK"
sudo modprobe sch_netem && echo "netem OK"
```

## 3. Files in this repository

| **File**                                               | **What it does**                                                                                                                                                                  |
|--------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `Scripts/setup-network.sh`                           | Creates the six namespaces, veth links, addresses, default routes and IP forwarding. Ends with a ping from GW-A to GW-B's WAN address.                                            |
| `Scripts/wg-up.sh`                                   | Creates `wg0` on GW-A (two peers: GW-B and RC), GW-B and RC. Sets MTU 1440 and the routes.                                                                                        |
| `Scripts/tunnel.sh`                                    | Stops any running tunnel, then starts one. `MODE` is `none`, `wg`, `udp` or `tcp`.                                                                                                |
| `Scripts/measure.sh`                                   | Applies loss with `tc netem`, captures the handshake, then captures the 64 B and 1400 B overhead packets (outside and inside). Saves `.pcap` and `.pcapng` files in `~/captures`. |
| `Scripts/bench.sh`                                     | Runs iperf3 TCP and UDP, a 100-ping RTT test and an mpstat CPU sample. Appends one row to ~/results/results.csv. Only one copy can run at a time.                                 |
| `configs/`                                             | OpenVPN files: `server-udp.conf`, `client-udp.conf`, `rc-udp.conf`, the TCP copies, and `ccd/client1`.                                                                            |
| `captures/`                                            | The `.pcapng` evidence files.                                                                                                                                                     |
| `results/results.csv`                                  | Raw benchmark rows from the final run.                                                                                                                                            |
| `captures/log-MODE-lossL-runR.txt`                     | Output of each measure.sh run from Step 6. Check for failures with the grep in Step 6.                                                                                            |
| `results/handshake-wg.txt, results/handshake-ovpn.txt` | Per-run handshake times, written by the commands in Section 8b.                                                                                                                   |
| `report/`                                              | The technical report.                                                                                                                                                             |
| `screenshots/`                                         | Word document having all important annotated screenshots.                                                                                                                         |

## 4. Order of work

### Step 0: Prepare the VM

Take a VirtualBox snapshot (`clean-base`), install the packages above, and check the kernel modules.

### Step 1: Build the network

``` bash
bash ~/setup-network.sh
sudo ip netns exec hA traceroute -m 4 10.2.2.10
```

Expected: the last two lines show two replies from 192.0.2.6 with 0% loss. The traceroute shows hop 1 as 10.1.1.1, then `* * *`. This is correct: R-INET has no route to the site networks, so the sites cannot see each other until a tunnel is up.

After every VM restart, run bash ~/setup-network.sh again, because the namespaces, tunnels, and loss rules don't survive a restart. The keys, configs, and captures do.

### Step 2: WireGuard

Generate the keys on the machine that will use them. Private keys are never shared or committed. Only the `.pub` files may be shared.

``` bash
mkdir -p ~/wg && cd ~/wg
for n in gwa gwb rc; do wg genkey | tee $n.key | wg pubkey > $n.pub; done
cd ~
ls ~/wg
```

Make the tunnel and Verify (send traffic first, because the handshake starts on the first packet):

``` bash
bash ~/wg-up.sh
sudo ip netns exec hA ping -c 3 10.2.2.10        # site A to site B
sudo ip netns exec rc ping -c 3 10.2.2.10        # remote laptop to site B
sudo ip netns exec rc ping -c 3 10.1.1.10        # remote laptop to site A
sudo ip netns exec hB ping -c 3 10.100.0.2       # site B to remote laptop
sudo ip netns exec gwA wg show wg0 latest-handshakes
```

Expected: all pings 0% loss, and both peers show a non-zero handshake time.

### Step 3: WireGuard overhead and the MTU failure

Run the capture for `S=64` and again for `S=1400`:

``` bash
mkdir -p ~/captures
S=64
sudo timeout 12 ip netns exec gwA tcpdump -i gwA-wan -n -v -w ~/captures/wg-outside-$S.pcap \
     'udp and src host 192.0.2.1 and dst port 51820' &
sudo timeout 12 ip netns exec gwA tcpdump -i wg0 -n -v -w ~/captures/wg-inside-$S.pcap \
     'icmp and icmp[icmptype] = icmp-echo' &
sleep 1
sudo ip netns exec hA ping -c 5 -s $S 10.2.2.10
wait
```

Read the lengths with `tcpdump -r FILE -n -v | grep -o 'length [0-9]*'`. Use the first number of each pair (full IP packet length).

Path MTU Discovery with the correct MTU (1440):

``` bash
sudo ip netns exec hA ping -c 2 -M do -s 1412 10.2.2.10    # succeeds
sudo ip netns exec hA ip route flush cache
sudo timeout 8 ip netns exec gwA tcpdump -i gwA-lan -n -w ~/captures/icmp-fragneeded.pcap 'icmp' &
sleep 2
sudo ip netns exec hA ping -c 1 -M do -s 1413 10.2.2.10    # "Frag needed and DF set (mtu = 1440)"
wait
```

Deliberate failure, MTU 1500 (fragmentation):

``` bash
sudo ip netns exec gwA ip link set wg0 mtu 1500
sudo ip netns exec gwB ip link set wg0 mtu 1500
sudo timeout 8 ip netns exec gwA tcpdump -i gwA-wan -n 'ip[6:2] & 0x3fff != 0' &
sleep 1
sudo ip netns exec hA ping -c 2 -M do -s 1472 10.2.2.10
wait
```

Black hole (R-INET drops fragments, so TCP stalls with no error):

``` bash
sudo ip netns exec hB pkill iperf3 2>/dev/null || true
sudo ip netns exec hB iperf3 -s -D
sudo ip netns exec rinet iptables -A FORWARD -f -j DROP
sudo ip netns exec hA iperf3 -c 10.2.2.10 -t 10          # 0.00 bits/sec in every row
# restore
sudo ip netns exec rinet iptables -F FORWARD
sudo ip netns exec gwA ip link set wg0 mtu 1440
sudo ip netns exec gwB ip link set wg0 mtu 1440
sudo ip netns exec hA iperf3 -c 10.2.2.10 -t 5           # throughput returns
```

Blocking ICMP on R-INET does not create a black hole here, because the fragmentation happens at GW-A and the ICMP messages never cross R-INET. Dropping fragments does.

### Step 4: OpenVPN

``` bash
make-cadir ~/easy-rsa && cd ~/easy-rsa
./easyrsa --batch init-pki
./easyrsa --batch build-ca nopass
./easyrsa --batch gen-req server nopass
./easyrsa --batch sign-req server server
./easyrsa --batch gen-req client1 nopass      # site-B gateway
./easyrsa --batch sign-req client client1      
./easyrsa --batch gen-req client2 nopass      # remote laptop
./easyrsa --batch sign-req client client2    
mkdir -p ~/easy-rsa/ccd
echo "iroute 10.2.2.0 255.255.255.0" > ~/easy-rsa/ccd/client1
```

Then copy the configs from `configs/` into `~/easy-rsa`. Two details matter:

- The server uses `server 10.200.0.0 255.255.255.248` (a /29), because OpenVPN's server mode rejects a /30.
- `client-config-dir` must be an absolute path, because `--daemon` changes the working directory.

The TCP configs are copies of the UDP ones with the protocol set to `tcp-server` / `tcp-client` and the port set to 1195.

### Step 5: Switch modes

``` bash
bash ~/tunnel.sh udp      # or: none | wg | tcp
sudo ip netns exec hA ping -c 3 10.2.2.10
sudo ip netns exec rc ping -c 3 10.2.2.10
sudo ip netns exec hB ping -c 3 10.200.0.3      # OpenVPN only: reply path to RC
```

Only one tunnel runs at a time, because OpenVPN uses `tun0` and fixed ports.

### Step 6: Handshake and overhead at 0%, 2% and 5% loss

``` bash
for mode in wg udp tcp; do
  for loss in 0 2 5; do
    for run in 1 2 3; do
      bash ~/measure.sh $mode $loss $run > ~/captures/log-$mode-loss$loss-run$run.txt 2>&1
    done
  done
done
```

Check the handshake files:

Each mode should give 18: a .pcap and a .pcapng for each of the nine runs.

``` bash
ls ~/captures | grep "handshake-wg-loss" | wc -l

ls ~/captures | grep "handshake-udp-loss" | wc -l

ls ~/captures | grep "handshake-tcp-loss" | wc -l
```

Check the logs for real failures:

``` bash
grep -il "unable\|refused\|no such\|failed" ~/captures/log-*.txt
```

No output means no failures were recorded. If any file is listed, open it and read the message before you go on.

Handshake time definition (the same for all three setups):

- WireGuard: first handshake initiation (length 148) to the first data packet after the response.
- OpenVPN-UDP: first `P_CONTROL_HARD_RESET_CLIENT_V2` to the first `P_DATA_V2`.
- OpenVPN-TCP: first TCP SYN to the first `P_DATA_V2`.
- OpenVPN is measured for site B only (192.0.2.6). The remote laptop's connection (198.51.100.50) is filtered out.

### Step 7: Throughput, latency and CPU

Quick trial first (one run, about 2 minutes):

``` bash
mkdir -p ~/bench-test
OUT=$HOME/bench-test bash ~/bench.sh wg 0 1
tail -1 ~/bench-test/results.csv
rm -rf ~/bench-test
```

Full matrix, 4 setups x 3 loss levels x 3 runs = 36 runs:

``` bash
for mode in none wg udp tcp; do
  for loss in 0 2 5; do
    for run in 1 2 3; do
      bash ~/bench.sh $mode $loss $run
    done
  done
done
```

Each run takes about 2 minutes (two 30 s iperf3 tests, a 10 s drain, 100 pings at 0.2 s, plus tunnel start-up), so the full matrix takes roughly 1 to 1.5 hours. Step 6 takes roughly 40 minutes. These are estimates, so time your first run.

The `none` baseline is measured between the gateways (GW-A to GW-B WAN address), because the sites are not routable without a tunnel.

### Step 8: Summary statistics

**8a. Throughput, RTT and CPU:**

``` python
python3 - << 'EOF'
import csv, statistics as st, collections, os
rows = list(csv.DictReader(open(os.path.expanduser('~/results/results.csv'))))
g = collections.defaultdict(list)
for r in rows:
    g[(r['mode'], r['loss_pct'])].append(r)
def f(rs, k, d):
    v = [float(r[k]) for r in rs if r[k] != 'NA']
    if not v:
        return 'NA'
    sd = st.stdev(v) if len(v) > 1 else 0
    return f"{st.mean(v):.{d}f} ± {sd:.{d}f} (n={len(v)}, range {min(v):.{d}f}{max(v):.{d}f})"
for (m, l), rs in sorted(g.items()):
    print(f"{m:5} loss={l}%")
    print(f"   TCP        {f(rs,'tcp_mbps',1)}")
    print(f"   UDP        {f(rs,'udp_mbps',2)}")
    print(f"   UDP loss   {f(rs,'udp_loss_pct',1)}")
    print(f"   RTT        {f(rs,'rtt_avg_ms',2)}")
    print(f"   CPU        {f(rs,'cpu_busy_pct',1)}")
print()
print("Runs with a failed UDP test:")
for r in rows:
    if r['udp_mbps'] == 'NA':
        print(f"   {r['mode']} loss {r['loss_pct']}% run {r['run']}: {r['error'][:60]}")
EOF
```

**8b. Handshake times:**

**WireGuard handshake times (save to a file):**

``` bash
cd ~/captures
for f in handshake-wg-loss*-run*.pcap; do
  echo -n "$f: "
  tcpdump -r $f -n -tt 2>/dev/null \
    | awk '/length 148/ && !i {t1=$1; i=1}
           /length 92/ && !r {tr=$1; r=1}
           /length 128/ && r && !d {td=$1; d=1}
           END {printf "round trip %.2f ms, handshake time %.2f ms\n", (tr-t1)*1000, (td-t1)*1000}'
done > ~/results/handshake-wg.txt
cat ~/results/handshake-wg.txt
```

**OpenVPN handshake times, site B only (save to a file):**

``` bash
cd ~/captures
for f in handshake-udp-loss*-run*.pcap handshake-tcp-loss*-run*.pcap; do
  echo -n "$f: "
  tshark -d tcp.port==1195,openvpn -r $f \
    -Y "openvpn || tcp.flags.syn==1" \
    -T fields -e frame.time_epoch -e ip.src -e _ws.col.info 2>/dev/null \
    | awk -F'\t' '$2=="192.0.2.6" && !s && ($3 ~ /\[SYN\]|HARD_RESET_CLIENT/) {s=$1}
                  $2=="192.0.2.6" && s && !d && $3 ~ /P_DATA_V2/ {d=1; printf "site-B handshake time %.2f ms\n", ($1-s)*1000}'
done > ~/results/handshake-ovpn.txt
cat ~/results/handshake-ovpn.txt
```

**Handshake summary table (mean, SD, median, n):**

``` python
python3 - << 'EOF'
import re, glob, os, statistics as st, collections
d = collections.defaultdict(list)
for fn in glob.glob(os.path.expanduser('~/results/handshake-*.txt')):
    for line in open(fn):
        m = re.search(r'handshake-(\w+)-loss(\d+)-run\d+\.pcap.*?handshake time ([\d.]+) ms', line)
        if m:
            d[(m.group(1), m.group(2))].append(float(m.group(3)))
for (mode, loss), v in sorted(d.items()):
    sd = st.stdev(v) if len(v) > 1 else 0
    print(f"{mode} loss={loss}%  n={len(v)}  mean {st.mean(v):.2f}  sd {sd:.2f}  median {st.median(v):.2f}")
EOF
```

**8c. Overhead:**

``` bash

python3 - << 'EOF'
import glob, os, re, subprocess, collections
C = os.path.expanduser('~/captures')
def requests(path):
    out = subprocess.run(['tcpdump', '-r', path, '-n', '-v'],
                         capture_output=True, text=True).stdout
    counts = collections.Counter(int(x) for x in re.findall(r'length (\d+)\)', out))
    return [l for l, c in counts.items() if c == 5]
res = collections.defaultdict(list)
for f in sorted(glob.glob(os.path.join(C, 'overhead-*.pcapng'))):
    m = re.search(r'overhead-(\w+)-loss(\d+)-run(\d+)-(\d+)\.pcapng', f)
    if not m:
        continue
    mode, loss, run, size = m.groups()
    inside = os.path.join(C, f'inside-{mode}-loss{loss}-run{run}-{size}.pcapng')
    o, i = requests(f), requests(inside)
    if len(o) != 1 or len(i) != 1:
        print('CHECK', os.path.basename(f), 'outer', o, 'inner', i)
        continue
    res[(mode, size)].append((o[0], i[0]))
for (mode, size), v in sorted(res.items()):
    outer = sorted(set(a for a, b in v))
    inner = sorted(set(b for a, b in v))
    over = outer[0] - inner[0]
    pct = 100 * over / inner[0]
    print(f"{mode} {size}B  outer {outer}  inner {inner}  overhead {over} B ({pct:.1f}%)  n={len(v)}")
EOF
```

**8d. Latency added:**

``` bash

python3 - << 'EOF'
import csv, statistics as st, collections, os
rows = list(csv.DictReader(open(os.path.expanduser('~/results/results.csv'))))
g = collections.defaultdict(list)
for r in rows:
    if r['rtt_avg_ms'] != 'NA':
        g[(r['mode'], r['loss_pct'])].append(float(r['rtt_avg_ms']))
for mode in ['wg', 'udp', 'tcp']:
    for loss in ['0', '2', '5']:
        added = st.mean(g[(mode, loss)]) - st.mean(g[('none', loss)])
        print(f"{mode} loss={loss}%  latency added {added:.2f} ms")
EOF
```

## 5. Quick check: expected results

If your setup is correct you should see:

| **Check**                            | **Expected**                                 |
|--------------------------------------|----------------------------------------------|
| hA to hB ping through WireGuard      | 3 of 3 replies                               |
| `wg show wg0 latest-handshakes`      | Non-zero time for GW-B and RC                |
| WireGuard overhead, 64 B payload     | inner 92, outer 156, overhead 64 B (69.6%)   |
| WireGuard overhead, 1400 B payload   | inner 1428, outer 1500, overhead 72 B (5.0%) |
| OpenVPN-UDP overhead, 64 B / 1400 B  | 52 B (56.5%) / 52 B (3.6%)                   |
| OpenVPN-TCP overhead, 64 B / 1400 B  | 78 B (84.8%) / 78 B (5.5%)                   |
| `ping -M do -s 1412` with MTU 1440   | succeeds                                     |
| `ping -M do -s 1413` with MTU 1440   | ICMP "Frag needed and DF set (mtu = 1440)"   |
| MTU 1500 plus fragment-dropping rule | iperf3 shows 0.00 bits/sec in every row      |

Exact throughput and CPU values depend on your VM, so expect different numbers. The ordering and the overhead bytes should match.

## 6. Why the WireGuard overhead is 64 and 72 bytes, not 60

The fixed cost is 60 bytes: 20 (outer IP) + 8 (UDP) + 16 (WireGuard header) + 16 (authentication tag). WireGuard also pads the inner packet to a multiple of 16 bytes before encrypting. A 92-byte inner packet is padded by 4 bytes, and a 1428-byte one by 12, which gives 64 and 72.

## 7. Known limitations and decisions

- Everything is emulated on one VM. Links are veth pairs, so absolute throughput is not realistic. Compare setups with each other, not with real networks.
- 3 runs per condition (the rubric minimum). The proposal said 5.
- Loss is varied (0, 2, 5%). Delay is not varied. The proposal listed both.
- CPU is host-wide from `mpstat`, not per gateway from `pidstat` as proposed.
- UDP throughput and loss are not used to compare tunnels. The no-tunnel row already loses 13 to 26% of UDP packets at 0% and 2% loss, so the loss comes from the test load on this VM.
- Attempt 1 offered UDP at 200 Mb/s and the iperf3 control connection failed in 6 of 36 runs at 5% loss. Attempt 2 (final) offers 20 Mb/s. Only attempt 2 is reported.
- Two summary rows have n = 2, because a UDP test failed in one run. Their TCP values are still valid.
- OpenVPN uses 10.200.0.0/29, not /30, because server mode rejects /30.
- One WireGuard interface (`wg0` on GW-A) serves both the site-to-site peer and the remote client, on UDP 51820.
- The black hole is created by dropping IP fragments on R-INET, not by blocking ICMP.

## 8. Security note

Do not submit or publish `*.key` files or `~/easy-rsa/pki/private`. Anyone holding a private key can impersonate that node. The `.pub` files and certificates are safe to share.
