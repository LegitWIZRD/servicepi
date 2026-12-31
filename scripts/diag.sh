#!/bin/bash
# ServicePi diagnostic bundle: one pasteable snapshot for DNS / proxy / stack
# trouble. Read-only. Run as root (sudo) from any directory.
set -u
INSTALL_DIR="${SERVICEPI_INSTALL_DIR:-/opt/servicepi}"

section() { printf '\n=== %s ===\n' "$1"; }
section 'host'
hostname; hostname -I 2>/dev/null || true; date; cat /etc/resolv.conf 2>/dev/null || true
section 'systemd-resolved'
systemctl is-active systemd-resolved 2>/dev/null || true
systemctl is-enabled systemd-resolved 2>/dev/null || true
resolvectl status 2>/dev/null | head -30 || true
section 'port 53'
ss -tulpn 2>/dev/null | grep ':53 ' || echo 'no :53 listener'
section 'ufw'
ufw status 2>/dev/null | grep -E '53|Status' || echo 'ufw unavailable'
section 'containers'
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' 2>/dev/null || echo 'docker unavailable'
section 'dns checks'
dig @127.0.0.1 example.com +short +time=2 +tries=1 2>/dev/null || echo 'dig @127.0.0.1 failed'
dig @"$(hostname -I 2>/dev/null | awk '{print $1}')" example.com +short +time=2 +tries=1 2>/dev/null || echo 'dig @host-ip failed'
section 'pihole log (last 30)'
docker logs servicepi-pihole --tail=30 2>&1 || true
section 'proxy log (last 20)'
docker logs servicepi-proxy --tail=20 2>&1 || true
section 'env (names only)'
grep -E '^(PI_IP|PIHOLE_DNS|TZ)=' "$INSTALL_DIR/.env" 2>/dev/null || echo '.env not found'
