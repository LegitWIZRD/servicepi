#!/bin/bash
# ServicePi agent-friendly installer: unattended, idempotent, secret-safe.
# Designed to be run by an AI agent (or a human) on a fresh Debian/Ubuntu Pi:
#   sudo ./scripts/agent-install.sh [install-dir]
# Overrides (env): SERVICEPI_TZ, SERVICEPI_PI_IP, SERVICEPI_OLLAMA_URL,
#   SERVICEPI_SKIP_DOCKER_INSTALL=1 if Docker is already installed.
#   SERVICEPI_METRICS=1 to also install the host metrics collector (default: off).
#   SERVICEPI_STORAGE_FOLDER=/path -- Docker data-root folder fallback (no NVMe).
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

# Optional folder storage (no spare NVMe): SERVICEPI_STORAGE_FOLDER=/path
# Docker data-root moves before the stack starts, so restart Docker first.
if [ -n "${SERVICEPI_STORAGE_FOLDER:-}" ]; then
  log "Configuring Docker storage folder: $SERVICEPI_STORAGE_FOLDER"
  scripts/setup-nvme-storage.sh --folder "$SERVICEPI_STORAGE_FOLDER" --yes
  systemctl restart docker
fi

# Provision .env before starting the stack. Shared with install.sh /
# update-pi.sh: generates on first run, backfills only empty/missing
# required values afterwards, never rotates live secrets, and honours
# SERVICEPI_TZ / SERVICEPI_PI_IP / SERVICEPI_OLLAMA_URL.
if [ ! -f scripts/ensure-env.sh ]; then
  echo scripts/ensure-env.sh not found. >&2; exit 1
fi
chmod +x scripts/ensure-env.sh
scripts/ensure-env.sh "$INSTALL_DIR"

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
for _ in $(seq 1 12); do
  if curl -fsS http://127.0.0.1/health >/dev/null 2>&1; then log 'ServicePi is up.'; break; fi
  sleep 5
done
curl -fsS http://127.0.0.1/health >/dev/null || log 'Dashboard not answering yet — check: docker compose ps / logs'
IP=$(hostname -I | awk '{print $1}')
log "Dashboard: http://$IP/  Settings: http://$IP/settings.html"
log 'Next: open Settings to change timezone, DNS, URLs and passwords without editing files.'
