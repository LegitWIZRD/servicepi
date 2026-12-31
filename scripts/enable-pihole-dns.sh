#!/bin/bash
# Enable Pi-hole DNS (port 53) via docker-compose.pihole-dns.yml.
# Idempotent. Survives scripts/update-pi.sh, which applies the override
# automatically when the file is present.
set -euo pipefail

INSTALL_DIR=${INSTALL_DIR:-/opt/servicepi}
if [ "$EUID" -ne 0 ]; then echo 'Run as root (sudo).' >&2; exit 1; fi
cd "$INSTALL_DIR"

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    COMPOSE=(docker compose)
else
    COMPOSE=(docker-compose)
fi

# Fail loudly if something else already owns :53 (e.g. dnsmasq, unbound).
# Loopback stubs (127.0.0.53 / 127.0.0.54 systemd-resolved) are fine.
if command -v ss >/dev/null 2>&1; then
    if ss -tulpn 2>/dev/null | grep -E ':(53) ' | grep -vE '127\.0\.0\.(53|54)(%|:)' | grep -qv 'servicepi-pihole'; then
        echo 'ERROR: port 53 is already bound by another process:' >&2
        ss -tulpn 2>/dev/null | grep -E ':(53) ' >&2 || true
        echo 'Free port 53 first and re-run.' >&2
        exit 1
    fi
fi

if command -v ufw >/dev/null 2>&1; then
    ufw allow 53/tcp >/dev/null 2>&1 || true
    ufw allow 53/udp >/dev/null 2>&1 || true
fi

"${COMPOSE[@]}" -f docker-compose.yml -f docker-compose.pihole-dns.yml up -d pihole

for _ in $(seq 1 30); do
    if command -v dig >/dev/null 2>&1 && dig @127.0.0.1 example.com +short +time=2 +tries=1 2>/dev/null | grep -qE '^[0-9]'; then
        echo 'OK: Pi-hole answering DNS on 127.0.0.1:53.'
        exit 0
    fi
    sleep 2
done
echo 'WARNING: pihole restarted but DNS not answering yet; check docker logs servicepi-pihole --tail=50' >&2
exit 1
