#!/bin/bash
echo "=== 1. TIMESTAMP & SYSTEM UPTIME ==="
date -Iseconds
uptime

PHYS_IFACE=$(ip route show default | grep -v "tun" | awk '{print $5}' | head -n 1)
BRIDGE_IP=$(pgrep -xa sslocal | sed -nE 's/.*-s ([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+):.*/\1/p' | head -n 1)

echo -e "\n=== 2. ROUTING TABLE & DEFAULT GATEWAY ==="
ip route show
ip rule show

echo -e "\n=== 3. INTERFACE STATS & PACKET DROPS/ERRORS ==="
if [ -n "$PHYS_IFACE" ]; then
    ip -s link show "$PHYS_IFACE"
else
    echo "Physical default interface not detected"
fi
ip -s link show tun0 2>/dev/null || echo "tun0 missing"

echo -e "\n=== 4. ACTIVE TCP SOCKETS (LOCAL SOCKS & UPSTREAM BRIDGE) ==="
ss -tnp | grep -E "1080|443|openvpn|sslocal" || echo "No matching TCP sockets"

echo -e "\n=== 5. LAYERED CONNECTIVITY ISOLATION ==="
# A. Physical underlay reachability to active Shadowsocks bridge (bypasses tun0 via /32 route)
if [ -n "$BRIDGE_IP" ]; then
    nc -zv -w 3 "$BRIDGE_IP" 443 2>&1
else
    echo "No active sslocal bridge IP detected"
fi
# B. Inside-tunnel ICMP ping to PIA internal gateway/DNS (10.0.0.243)
ping -c 2 -W 2 10.0.0.243 2>&1
# C. Inside-tunnel raw IP HTTPS (bypasses DNS)
curl -I -sS --max-time 4 https://1.1.1.1/cdn-cgi/trace 2>&1 | head -n 5
# D. Inside-tunnel DNS resolution (tests 10.0.0.243 via tun0)
resolvectl query cloudflare.com 2>&1 | head -n 5

echo -e "\n=== 6. RECENT OPENVPN & SSLOCAL LOGS (LAST 25 LINES) ==="
echo "--- /var/log/openvpn-pia.log ---"
tail -n 25 /var/log/openvpn-pia.log 2>/dev/null
echo "--- /var/log/sslocal-pia.log ---"
tail -n 25 /var/log/sslocal-pia.log 2>/dev/null

echo -e "\n=== 7. RECENT NETWORKMANAGER / DHCP / KERNEL EVENTS ==="
journalctl -u NetworkManager -u systemd-resolved --since "15 minutes ago" --no-pager | tail -n 20

