#!/bin/bash
# Install (or refresh) the ServicePi host metrics collector.
#
# Usage: sudo scripts/install-metrics.sh [--yes|--no] [install-dir]
#   --yes  install without asking (unattended / agent installs)
#   --no   do nothing, succeed (explicit opt-out)
# No flag: prompt only when stdin is a terminal; default No.
# SERVICEPI_METRICS=1 / =0 overrides the prompt in non-interactive runs.
#
# Idempotent: safe to re-run from install.sh and update-pi.sh. The
# collector runs host-side as a systemd timer (30s) and writes
# configs/iot/system_metrics.json for GET /api/system/metrics.
set -euo pipefail

MODE=""
INSTALL_DIR="/opt/servicepi"
for arg in "$@"; do
  case "$arg" in
    --yes) MODE=yes ;;
    --no) MODE=no ;;
    --help|-h) echo "Usage: $0 [--yes|--no] [install-dir]"; exit 0 ;;
    /*) INSTALL_DIR="$arg" ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done
if [ "${SERVICEPI_METRICS:-}" = "1" ]; then MODE=yes; elif [ "${SERVICEPI_METRICS:-}" = "0" ]; then MODE=no; fi
if [ -z "$MODE" ]; then
  if [ -t 0 ]; then
    printf 'Install the host metrics collector? (dashboard shows real host/container data) [y/N] '
    read -r -t 60 answer || answer=""
    case "${answer:-}" in y|Y|yes|YES) MODE=yes ;; *) MODE=no ;; esac
  else
    MODE=no
  fi
fi
if [ "$MODE" = "no" ]; then
  echo 'Host metrics collector not installed (opt-in). Run scripts/install-metrics.sh --yes to enable it later.'
  exit 0
fi
if [ "$EUID" -ne 0 ]; then echo 'This script must be run as root (use sudo)' >&2; exit 1; fi
COLLECTOR="$INSTALL_DIR/scripts/collect-metrics.py"
TEMPLATES="$INSTALL_DIR/scripts/systemd"
[ -f "$COLLECTOR" ] || { echo "Collector not found: $COLLECTOR" >&2; exit 1; }
[ -f "$TEMPLATES/servicepi-metrics.service" ] || { echo "Unit templates not found: $TEMPLATES" >&2; exit 1; }
chmod +x "$COLLECTOR"
python3 -m py_compile "$COLLECTOR"
sed "s|__INSTALL_DIR__|$INSTALL_DIR|g" "$TEMPLATES/servicepi-metrics.service" > /etc/systemd/system/servicepi-metrics.service
sed "s|__INSTALL_DIR__|$INSTALL_DIR|g" "$TEMPLATES/servicepi-metrics.timer" > /etc/systemd/system/servicepi-metrics.timer
systemctl daemon-reload
systemctl enable --now servicepi-metrics.timer
timeout 20 python3 "$COLLECTOR" --output "$INSTALL_DIR/configs/iot/system_metrics.json" || echo 'First collection failed; timer will retry.' >&2
[ -f "$INSTALL_DIR/configs/iot/system_metrics.json" ] && echo 'Host metrics collector installed and reporting.' || echo 'Collector installed, but no metrics file yet.'
