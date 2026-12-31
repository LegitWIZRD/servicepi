#!/bin/bash
# ServicePi single entry point.
#   sudo scripts/servicepi.sh install [--yes] [--enable-dns] [--metrics] [--storage-folder PATH] [install-dir]
#   sudo scripts/servicepi.sh update [--dry-run|--backup-only]
#   sudo scripts/servicepi.sh uninstall [--partial|--full|--dry-run]
#   sudo scripts/servicepi.sh enable-dns
#   sudo scripts/servicepi.sh status
#   scripts/servicepi.sh help
# Implementation lives in install.sh / update-pi.sh / uninstall.sh /
# enable-pihole-dns.sh; this script only dispatches. Do not add a second
# installer here.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${SERVICEPI_INSTALL_DIR:-/opt/servicepi}"

usage() {
  echo "Usage: sudo scripts/servicepi.sh <install|update|uninstall|enable-dns|status|help> [options]"
}

case "${1:-help}" in
  install)
    shift; exec "${SCRIPT_DIR}/install.sh" "$@" ;;
  update)
    shift; exec "${SCRIPT_DIR}/update-pi.sh" "$@" ;;
  uninstall)
    shift; exec "${SCRIPT_DIR}/uninstall.sh" "$@" ;;
  enable-dns)
    exec "${SCRIPT_DIR}/enable-pihole-dns.sh" ;;
  status)
    cd "${INSTALL_DIR}"
    docker compose --env-file .env -f docker-compose.yml ps ;;
  help|--help|-h)
    usage ;;
  *)
    echo "Unknown command: $1" >&2
    usage >&2
    exit 1 ;;
esac
