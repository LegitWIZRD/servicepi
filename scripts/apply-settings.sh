#!/bin/bash
# Apply Settings-page changes to .env on the HOST, then optionally restart.
#
# The dashboard container cannot (and must not) write .env or recreate
# containers. Settings saved in the UI live in configs/iot/settings.json
# (bind-mounted from the iot-service). This script is the only bridge:
# it merges those values into .env, backs .env up first, chmod 600,
# and with --restart recreates the stack. Run as root / the service user.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname -- "$SCRIPT_DIR")"
SETTINGS_FILE="${SETTINGS_FILE:-$ROOT/configs/iot/settings.json}"
ENV_FILE="${ENV_FILE:-$ROOT/.env}"
RESTART=0
if [ "${1:-}" = "--restart" ]; then
  RESTART=1
elif [ -n "${1:-}" ]; then
  echo "Usage: $0 [--restart]" >&2
  exit 2
fi

if [ ! -f "$SETTINGS_FILE" ]; then
  echo "No staged settings yet: $SETTINGS_FILE" >&2
  exit 1
fi

python3 - "$SETTINGS_FILE" "$ENV_FILE" <<'PY'
import json, os, sys
from pathlib import Path
# Only these keys map 1:1 onto .env variables. Runtime-only keys
# (service_name, log_level, update_interval, *_pin) are read by the IoT
# service from settings.json itself and must NOT be written to .env.
# Keep in sync with the restart-effect keys in configs/iot/settings_store.py.
# Removed from the Settings UI (#160): COMPOSE_PROJECT_NAME (new stack),
# WORDPRESS_DB_PASSWORD / WORDPRESS_DB_ROOT_PASSWORD (live DB volumes).
ENV_KEYS = {
    'TZ', 'PI_IP', 'CORS_ORIGINS', 'PIHOLE_DNS',
    'PIHOLE_PASSWORD', 'N8N_HOST', 'N8N_WEBHOOK_URL', 'N8N_TIMEZONE',
    'WORDPRESS_DB_USER', 'WORDPRESS_DB_NAME', 'WORDPRESS_TABLE_PREFIX',
    'OLLAMA_BASE_URL',
    'OPENWEBUI_SECRET_KEY', 'ENABLE_RAG_WEB_SEARCH', 'RAG_WEB_SEARCH_ENGINE',
    'SEARXNG_SECRET_KEY', 'SEARXNG_BASE_URL', 'SEARXNG_QUERY_URL', 'ADMIN_TOKEN',
}
stored = json.loads(Path(sys.argv[1]).read_text(encoding='utf-8'))
updates = {}
for key, value in stored.items():
    if key not in ENV_KEYS or value in ('', None):
        continue
    updates[key] = 'True' if value is True else 'False' if value is False else str(value)
if not updates:
    print('No .env updates staged in settings.json')
    raise SystemExit(0)
env_path = Path(sys.argv[2])
if env_path.exists():
    backup = Path(str(env_path) + '.bak')
    backup.write_text(env_path.read_text(encoding='utf-8'), encoding='utf-8')
    os.chmod(backup, 0o600)
    print(f'Backed up .env to {backup}')
lines = env_path.read_text(encoding='utf-8').splitlines() if env_path.exists() else []
seen = set()
merged = []
for line in lines:
    if '=' in line and not line.lstrip().startswith('#'):
        key = line.split('=', 1)[0].strip()
        if key in updates:
            merged.append(f'{key}={updates.pop(key)}'); seen.add(key); continue
    merged.append(line)
for key in sorted(updates):
    merged.append(f'{key}={updates[key]}')
    seen.add(key)
text = chr(10).join(merged).rstrip() + chr(10)
tmp = Path(str(env_path) + '.tmp')
tmp.write_text(text, encoding='utf-8')
os.chmod(tmp, 0o600)
os.replace(tmp, env_path)
print('Updated .env keys: ' + ', '.join(sorted(seen & ENV_KEYS)))
PY

if [ "$RESTART" -eq 1 ]; then
  cd "$ROOT"
  if command -v docker-compose >/dev/null 2>&1; then
    docker-compose up -d
  else
    docker compose up -d
  fi
  echo 'Stack recreated with staged settings.'
else
  echo 'Settings merged into .env. Re-run with --restart to apply them.'
fi
