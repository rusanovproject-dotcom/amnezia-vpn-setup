#!/bin/bash
# Recovery VPN: восстанавливает NAT + MSS clamping + поднимает интерфейс.
# ТОЛЬКО для Docker-варианта. Запускается каждые 5 минут через cron:
#   */5 * * * * /usr/local/bin/fix-vpn-all.sh
#
# Для native-варианта этот скрипт НЕ нужен — NAT и MSS лежат в PostUp awg0.conf
# и восстанавливаются сами при awg-quick up.

LOG=/var/log/vpn-nat-fix.log

# === NAT MASQUERADE на хосте === (eth0 — подставь свой выходной интерфейс)
if ! iptables -t nat -C POSTROUTING -s 10.8.1.0/24 -o eth0 -j MASQUERADE 2>/dev/null; then
    iptables -t nat -A POSTROUTING -s 10.8.1.0/24 -o eth0 -j MASQUERADE
    echo "$(date): Host NAT restored" >> "$LOG"
fi

# === MSS clamping внутри контейнера ===
if ! docker exec amnezia-awg iptables -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
    docker exec amnezia-awg iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    echo "$(date): Container MSS clamping restored" >> "$LOG"
fi

# === Если интерфейс awg0 упал — поднять заново ===
if ! docker exec amnezia-awg awg show awg0 >/dev/null 2>&1; then
    docker exec amnezia-awg awg-quick up /opt/amnezia/awg/awg0.conf
    echo "$(date): awg0 interface restored" >> "$LOG"
fi
