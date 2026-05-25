#!/bin/bash
# Проверка здоровья AmneziaWG. Положи как /usr/local/bin/awg-healthcheck.sh и запускай руками.
# Работает и для native, и для Docker (определяет сам).

echo "=== AWG interface ==="
awg show awg0 2>/dev/null || docker exec amnezia-awg awg show awg0

echo ""
echo "=== Listening port (49705/udp open) ==="
ss -ulnp | grep 49705

echo ""
echo "=== NAT MASQUERADE ==="
iptables -t nat -L POSTROUTING -nv | grep 10.8 || echo "NAT MISSING"

echo ""
echo "=== MSS clamping ==="
if docker ps -q -f name=amnezia-awg >/dev/null 2>&1; then
  docker exec amnezia-awg iptables -t mangle -L FORWARD -nv | grep TCPMSS || echo "MSS clamp MISSING"
else
  iptables -t mangle -L FORWARD -nv | grep TCPMSS || echo "MSS clamp MISSING"
fi

echo ""
echo "=== IP forwarding ==="
sysctl net.ipv4.ip_forward

echo ""
echo "=== UFW status ==="
ufw status numbered

echo ""
echo "=== fail2ban sshd ==="
fail2ban-client status sshd 2>/dev/null | head -10
