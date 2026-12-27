#!/bin/bash
# ServicePi agent-friendly installer: unattended, idempotent, secret-safe.
# Designed to be run by an AI agent (or a human) on a fresh Debian/Ubuntu Pi:
#   sudo ./scripts/agent-install.sh [install-dir]
# Overrides (env): SERVICEPI_TZ, SERVICEPI_PI_IP, SERVICEPI_OLLAMA_URL,
#   SERVICEPI_SKIP_DOCKER_INSTALL=1 if Docker is already installed.
#   SERVICEPI_METRICS=1 to also install the host metrics collector (default: off).
# Never prints generated secrets. Re-running keeps an existing .env.
set -euo pipefail

INSTALL_DIR="${1:-/opt/servicepi}"
REPO_URL="https://github.com/LegitWIZRD/servicepi.git"
log() { printf '[servicepi] %s\n' "$*"; }

if [ "${EUID:-$(id -u)}" -ne 0 ]; then echo 'Run with sudo.' >&2; exit 1; fi
if [ ! -f /etc/os-release ] || ! grep -q -E '^(ID|ID_LIKE)=' /etc/os-release; then echo 'Unsupported OS (Debian/Ubuntu expected).' >&2; exit 1; fi

if ! command -v docker >/dev/null 2>&1 && [ "${SERVICEPI_SKIP_DOCKER_INSTALL:-0}" != '1' ]; then
  log 'Installing Docker...'
  apt-get update -y && apt-get install -y docker.io docker-compose-v2 git curl wget
  systemctl enable --now docker
fi
command -v docker >/dev/null || { echo 'Docker is not available and SERVICEPI_SKIP_DOCKER_INSTALL=1. Install Docker first.' >&2; exit 1; }

if [ -d "$INSTALL_DIR/.git" ]; then
  log 'Updating existing checkout...'
  git -C "$INSTALL_DIR" pull --ff-only
else
  log "Cloning to $INSTALL_DIR ..."
  git clone "$REPO_URL" "$INSTALL_DIR"
fi
cd "$INSTALL_DIR"
chmod +x scripts/*.sh

if [ ! -f .env ]; then
  log 'Generating .env with random secrets (values are not printed)'
  cp .env.example .env
  python3 - <<'PY'
import os, secrets, subprocess
from pathlib import Path
def rnd(n=32): return secrets.token_hex(n)
values = {
    'PIHOLE_PASSWORD': rnd(12),
    'ADMIN_TOKEN': rnd(),
    'OPENWEBUI_SECRET_KEY': rnd(),
    'SEARXNG_SECRET_KEY': rnd(),
    'WORDPRESS_DB_PASSWORD': rnd(),
    'WORDPRESS_DB_ROOT_PASSWORD': rnd(),
}
if os.environ.get('SERVICEPI_TZ'): values['TZ'] = os.environ['SERVICEPI_TZ']
if os.environ.get('SERVICEPI_PI_IP'): values['PI_IP'] = os.environ['SERVICEPI_PI_IP']
if os.environ.get('SERVICEPI_OLLAMA_URL'): values['OLLAMA_BASE_URL'] = os.environ['SERVICEPI_OLLAMA_URL']
lines = Path('.env').read_text().splitlines()
seen = set()
out = []
for line in lines:
    if '=' in line and not line.lstrip().startswith('#') and line.split('=', 1)[0].strip() in values:
        key = line.split('=', 1)[0].strip(); out.append(f'{key}={values[key]}'); seen.add(key)
    else:
        out.append(line)
for key, value in values.items():
    if key not in seen: out.append(f'{key}={value}')
Path('.env').write_text(chr(10).join(out) + chr(10))
PY
  chmod 600 .env
else
  log 'Keeping existing .env (secrets untouched)'
fi

log 'Starting the stack...'
if docker compose version >/dev/null 2>&1; then
  docker compose pull || true
  docker compose up -d
else
  docker-compose pull || true
  docker-compose up -d
fi

# Host metrics collector: unattended installs stay opt-in via env only.
if [ "${SERVICEPI_METRICS:-0}" = '1' ]; then
  log 'Installing host metrics collector...'
  scripts/install-metrics.sh --yes "$INSTALL_DIR" || log 'Metrics collector install failed; continuing with status-only dashboard.'
fi

log 'Waiting for the dashboard health check...'
for i in $(seq 1 12); do
  if curl -fsS http://127.0.0.1/health >/dev/null 2>&1; then log 'ServicePi is up.'; break; fi
  sleep 5
done
curl -fsS http://127.0.0.1/health >/dev/null || log 'Dashboard not answering yet — check: docker compose ps / logs'
IP=$(hostname -I | awk '{print $1}')
log "Dashboard: http://$IP/  Settings: http://$IP/settings.html"
log 'Next: open Settings to change timezone, DNS, URLs and passwords without editing files.'
