#!/bin/bash
# Remove the ServicePi host metrics collector (timer + units).
#
# Usage: sudo scripts/uninstall-metrics.sh [--purge-data] [install-dir]
# Stops the timer and removes the systemd units. By default the last
# configs/iot/system_metrics.json is left in place (dashboard shows it
# as stale); pass --purge-data to delete it. Idempotent, non-interactive.
set -euo pipefail

PURGE=0
INSTALL_DIR="/opt/servicepi"
for arg in "$@"; do
  case "$arg" in
    --purge-data) PURGE=1 ;;
    --help|-h) echo "Usage: $0 [--purge-data] [install-dir]"; exit 0 ;;
    /*) INSTALL_DIR="$arg" ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done
if [ "${SERVICEPI_METRICS_PURGE:-}" = "1" ]; then PURGE=1; fi
if [ "$EUID" -ne 0 ]; then echo 'This script must be run as root (use sudo)' >&2; exit 1; fi
systemctl disable --now servicepi-metrics.timer >/dev/null 2>&1 || true
systemctl disable --now servicepi-metrics.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/servicepi-metrics.service /etc/systemd/system/servicepi-metrics.timer
systemctl daemon-reload
if [ "$PURGE" = "1" ]; then
  rm -f "$INSTALL_DIR/configs/iot/system_metrics.json"
  echo 'Host metrics collector removed (metrics file purged).'
else
  echo 'Host metrics collector removed (last metrics file kept; dashboard will show it as stale).'
fi
