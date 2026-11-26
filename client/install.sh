#!/usr/bin/env bash
# Istemci kurulumu. Kullanim: sudo ./install.sh tsproxy.ornek.com
set -euo pipefail

PROXY_HOST="${1:-}"
BURASI="$(cd "$(dirname "$0")" && pwd)"

if [ -z "$PROXY_HOST" ]; then
    echo "Kullanim: sudo $0 <proxy-alan-adi>   (ornek: tsproxy.ornek.com)" >&2
    exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
    echo "root olarak calistirin (sudo)." >&2
    exit 1
fi
for komut in cloudflared tailscale nmcli; do
    command -v "$komut" >/dev/null || { echo "Eksik: $komut" >&2; exit 1; }
done

# 1. Yerel kapi servisi
sed "s|PROXY_HOST|$PROXY_HOST|" "$BURASI/ts-cf-proxy.service" \
    > /etc/systemd/system/ts-cf-proxy.service

# 2. tailscaled'in kullanacagi proxy ayari
cat > /etc/tailscale-proxy.env <<EOF
HTTPS_PROXY=http://127.0.0.1:18888
HTTP_PROXY=http://127.0.0.1:18888
NO_PROXY=localhost,127.0.0.1,100.64.0.0/10,192.168.0.0/16,10.0.0.0/8
EOF
chmod 644 /etc/tailscale-proxy.env

# 3. Aga gore otomatik ac/kapa
install -m 755 "$BURASI/90-ts-proxy" /etc/NetworkManager/dispatcher.d/90-ts-proxy

systemctl daemon-reload
systemctl enable --now ts-cf-proxy.service

# Bu ag icin hemen karar ver
/etc/NetworkManager/dispatcher.d/90-ts-proxy "" up
journalctl -t ts-proxy -n 1 --no-pager -o cat || true
echo "Kuruldu. Durum: journalctl -t ts-proxy -n 5"
