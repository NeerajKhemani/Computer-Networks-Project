#!/bin/bash
# usage: bash ~/tunnel.sh none | wg | udp | tcp
set -e
MODE=$1
EZ=$HOME/easy-rsa

sudo pkill -x openvpn 2>/dev/null || true
sleep 1
for p in gwA:wg0 gwB:wg0 rc:wg0 gwA:tun0 gwB:tun0 rc:tun0; do
  sudo ip netns exec ${p%%:*} ip link del ${p##*:} 2>/dev/null || true
done

case $MODE in
  none) echo "No tunnel. Baseline is measured gateway to gateway." ;;
  wg)   bash ~/wg-up.sh ;;
  udp|tcp)
     cd $EZ
     sudo ip netns exec gwA openvpn --config server-$MODE.conf --daemon
     sleep 3
     sudo ip netns exec gwB openvpn --config client-$MODE.conf --daemon
     sudo ip netns exec rc  openvpn --config rc-$MODE.conf --daemon
     sleep 8 ;;
  *) echo "Unknown mode: $MODE"; exit 1 ;;
esac
echo "Mode: $MODE"
