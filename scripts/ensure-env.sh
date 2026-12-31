#!/bin/bash
# ServicePi .env provisioning -- single source of truth for install.sh,
# install.sh and update-pi.sh (via servicepi.sh).
#
# Why: docker-compose.yml marks five variables required with ${VAR:?}
# (PIHOLE_PASSWORD, WORDPRESS_DB_PASSWORD, WORDPRESS_DB_ROOT_PASSWORD,
# OPENWEBUI_SECRET_KEY, SEARXNG_SECRET_KEY). install.sh used to run
# docker compose up without ever creating .env, so a fresh install failed
# before any container started. update-pi.sh fresh-clone path had the same
# hole, and both could leave an .env copied from .env.example whose
# required values are empty (or CHANGEME_INSECURE_DEFAULT, which passes
# ${VAR:?} but is a known password).
#
# Behaviour (idempotent, non-interactive, secret-safe):
#   * No .env -> copy .env.example, generate every required secret, plus
#     ADMIN_TOKEN (fresh installs only).
#   * Existing .env -> keep every non-empty, non-placeholder value
#     untouched (never rotate a live secret); fill only
#     missing/empty/placeholder required values. ADMIN_TOKEN is left
#     alone on existing files so an update never silently locks the
#     Settings/update APIs behind an unknown token.
#   * Overrides, only for missing/empty values: SERVICEPI_TZ -> TZ,
#     SERVICEPI_PI_IP -> PI_IP, SERVICEPI_OLLAMA_URL -> OLLAMA_BASE_URL.
#   * Result is chmod 600 and re-validated; secrets are never printed.
#
# Usage: scripts/ensure-env.sh [install-dir]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${1:-$(dirname -- "$SCRIPT_DIR")}"
ENV_FILE="$INSTALL_DIR/.env"
TEMPLATE="$INSTALL_DIR/.env.example"

log() { printf '[servicepi-env] %s\n' "$*"; }

if ! command -v python3 >/dev/null 2>&1; then
  echo 'python3 is required to provision .env.' >&2
  exit 1
fi
if [ ! -f "$TEMPLATE" ]; then
  echo ".env.example not found: $TEMPLATE" >&2
  exit 1
fi

FRESH=0
if [ ! -f "$ENV_FILE" ]; then
  log 'Creating .env from .env.example (secrets generated, not printed)...'
  cp "$TEMPLATE" "$ENV_FILE"
  FRESH=1
else
  log 'Keeping existing .env; backfilling only missing/empty required values.'
fi

python3 - "$ENV_FILE" "$FRESH" <<'PYEOF'
import os, secrets, sys
from pathlib import Path
REQUIRED = ['PIHOLE_PASSWORD', 'WORDPRESS_DB_PASSWORD', 'WORDPRESS_DB_ROOT_PASSWORD', 'OPENWEBUI_SECRET_KEY', 'SEARXNG_SECRET_KEY']
PLACEHOLDERS = {'', 'CHANGEME_INSECURE_DEFAULT', 'CHANGEME', 'changeme', 'change-me', 'servicepi', 'default', 'password', 'example', 'changeme-insecure-default'}
FRESH_ONLY = ['ADMIN_TOKEN'] if sys.argv[2] == '1' else []
OVERRIDES = {'TZ': os.environ.get('SERVICEPI_TZ'), 'PI_IP': os.environ.get('SERVICEPI_PI_IP'), 'OLLAMA_BASE_URL': os.environ.get('SERVICEPI_OLLAMA_URL')}
LENGTHS = {'PIHOLE_PASSWORD': 12}
path = Path(sys.argv[1])
lines = path.read_text(encoding='utf-8').splitlines()
def raw_value(line):
    return line.split('=', 1)[1].strip().strip(chr(34) + chr(39)) if '=' in line else None
current = {}
for line in lines:
    if '=' in line and not line.lstrip().startswith('#'):
        current[line.split('=', 1)[0].strip()] = raw_value(line)
to_fill = {}
for key in REQUIRED + FRESH_ONLY:
    value = current.get(key)
    if value is None or value.strip() in PLACEHOLDERS:
        to_fill[key] = secrets.token_hex(LENGTHS.get(key, 32))
# On a fresh file the template default is not a user choice, so an override
# wins; on an existing file, never overwrite a value already set.
for key, override in OVERRIDES.items():
    if override and (sys.argv[2] == '1' or current.get(key) in (None, '')):
        to_fill[key] = override
filled = []
if to_fill:
    out = []
    for line in lines:
        if '=' in line and not line.lstrip().startswith('#'):
            key = line.split('=', 1)[0].strip()
            if key in to_fill:
                out.append(f'{key}={to_fill[key]}')
                filled.append(key)
                continue
        out.append(line)
    for key in REQUIRED + FRESH_ONLY + list(OVERRIDES):
        if key in to_fill and key not in filled:
            out.append(f'{key}={to_fill[key]}')
            filled.append(key)
    path.write_text(chr(10).join(out) + chr(10), encoding='utf-8')
final = {}
for line in path.read_text(encoding='utf-8').splitlines():
    if '=' in line and not line.lstrip().startswith('#'):
        final[line.split('=', 1)[0].strip()] = raw_value(line)
missing = [k for k in REQUIRED if not final.get(k) or final[k].strip() in PLACEHOLDERS]
if missing:
    print('ensure-env: required .env values still missing/placeholder: ' + ', '.join(missing), file=sys.stderr)
    raise SystemExit(1)
print('ensure-env: filled ' + (', '.join(sorted(set(filled))) if filled else '(none; existing values kept)'))
PYEOF

chmod 600 "$ENV_FILE"
log "Validated $ENV_FILE (mode 600). Secret values were not printed."
