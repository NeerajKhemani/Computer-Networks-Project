#!/bin/bash
set -e
NS="hA gwA rinet gwB hB rc"

for ns in $NS; do sudo ip netns add $ns; done

sudo ip link add hA-eth0  netns hA    type veth peer name gwA-lan netns gwA
sudo ip link add gwA-wan  netns gwA   type veth peer name rinet-a netns rinet
sudo ip link add rinet-b  netns rinet type veth peer name gwB-wan netns gwB
sudo ip link add gwB-lan  netns gwB   type veth peer name hB-eth0 netns hB
sudo ip link add rinet-rc netns rinet type veth peer name rc-eth0  netns rc

sudo ip netns exec hA    ip addr add 10.1.1.10/24    dev hA-eth0
sudo ip netns exec gwA   ip addr add 10.1.1.1/24     dev gwA-lan
sudo ip netns exec gwA   ip addr add 192.0.2.1/30    dev gwA-wan
sudo ip netns exec rinet ip addr add 192.0.2.2/30    dev rinet-a
sudo ip netns exec rinet ip addr add 192.0.2.5/30    dev rinet-b
sudo ip netns exec gwB   ip addr add 192.0.2.6/30    dev gwB-wan
sudo ip netns exec gwB   ip addr add 10.2.2.1/24     dev gwB-lan
sudo ip netns exec hB    ip addr add 10.2.2.10/24    dev hB-eth0
sudo ip netns exec rinet ip addr add 198.51.100.1/24 dev rinet-rc
sudo ip netns exec rc    ip addr add 198.51.100.50/24 dev rc-eth0

for ns in $NS; do sudo ip netns exec $ns ip link set lo up; done
for p in hA:hA-eth0 gwA:gwA-lan gwA:gwA-wan rinet:rinet-a rinet:rinet-b \
         rinet:rinet-rc gwB:gwB-wan gwB:gwB-lan hB:hB-eth0 rc:rc-eth0; do
  sudo ip netns exec ${p%%:*} ip link set ${p##*:} up
done

sudo ip netns exec hA  ip route add default via 10.1.1.1
sudo ip netns exec gwA ip route add default via 192.0.2.2
sudo ip netns exec gwB ip route add default via 192.0.2.5
sudo ip netns exec hB  ip route add default via 10.2.2.1
sudo ip netns exec rc  ip route add default via 198.51.100.1
for ns in gwA rinet gwB; do sudo ip netns exec $ns sysctl -qw net.ipv4.ip_forward=1; done

echo "Checking GW-A can reach GW-B's WAN address:"
sudo ip netns exec gwA ping -c 2 192.0.2.6
