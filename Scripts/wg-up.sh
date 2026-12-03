#!/bin/bash
set -e
K=$HOME/wg
GWA_PUB=$(cat $K/gwa.pub); GWB_PUB=$(cat $K/gwb.pub); RC_PUB=$(cat $K/rc.pub)

# GW-A
sudo ip netns exec gwA ip link add wg0 type wireguard
sudo ip netns exec gwA ip addr add 10.99.0.1/30 dev wg0
sudo ip netns exec gwA ip addr add 10.100.0.1/24 dev wg0
sudo ip netns exec gwA wg set wg0 private-key $K/gwa.key listen-port 51820 \
     peer $GWB_PUB endpoint 192.0.2.6:51820 allowed-ips 10.2.2.0/24,10.99.0.2/32 \
     peer $RC_PUB allowed-ips 10.100.0.2/32
sudo ip netns exec gwA ip link set wg0 mtu 1440 up
sudo ip netns exec gwA ip route add 10.2.2.0/24 dev wg0

# GW-B
sudo ip netns exec gwB ip link add wg0 type wireguard
sudo ip netns exec gwB ip addr add 10.99.0.2/30 dev wg0
sudo ip netns exec gwB wg set wg0 private-key $K/gwb.key listen-port 51820 \
     peer $GWA_PUB endpoint 192.0.2.1:51820 allowed-ips 10.1.1.0/24,10.99.0.1/32,10.100.0.0/24
sudo ip netns exec gwB ip link set wg0 mtu 1440 up
sudo ip netns exec gwB ip route add 10.1.1.0/24 dev wg0
sudo ip netns exec gwB ip route add 10.100.0.0/24 dev wg0

# RC
sudo ip netns exec rc ip link add wg0 type wireguard
sudo ip netns exec rc ip addr add 10.100.0.2/24 dev wg0
sudo ip netns exec rc wg set wg0 private-key $K/rc.key \
     peer $GWA_PUB endpoint 192.0.2.1:51820 allowed-ips 10.1.1.0/24,10.2.2.0/24,10.100.0.1/32
sudo ip netns exec rc ip link set wg0 mtu 1440 up
sudo ip netns exec rc ip route add 10.1.1.0/24 dev wg0
sudo ip netns exec rc ip route add 10.2.2.0/24 dev wg0
