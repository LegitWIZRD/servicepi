#!/bin/bash
# Back-compat shim. The single install implementation is install.sh
# (unattended via --yes / SERVICEPI_* env vars). Prefer:
#   sudo scripts/servicepi.sh install [--yes] [--enable-dns] [--metrics]
set -euo pipefail
exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/install.sh" "$@"
