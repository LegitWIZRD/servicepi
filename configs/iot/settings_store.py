#!/usr/bin/env python3
"""Schema-driven settings store for ServicePi.

Truth model (do not paper over it):
  * docker-compose interpolates only the host ``.env`` file. The iot-service
    container has no mount of the host checkout root and no Docker socket,
    so it must NEVER write ``.env`` or recreate containers directly.
  * This store persists to ``settings.json`` in the ``/app/config`` bind
    mount (host: ``configs/iot/settings.json``). That file survives restarts.
  * Runtime keys are read by app.py at startup. ``restart`` keys are staged
    here and exported as an ``.env`` snippet; the host applies them with
    ``scripts/apply-settings.sh`` (which backs up ``.env`` and recreates
    the stack). Secrets are write-only through the API and never returned.
"""
import json
import os
import re
from pathlib import Path

# key -> definition. ``env`` is the .env / compose variable name.
SCHEMA = {
    # General / host
    'TZ': {'label': 'Timezone', 'group': 'General', 'type': 'string', 'default': 'America/New_York', 'effect': 'restart', 'help': 'IANA timezone, e.g. America/Chicago, Europe/London.'},
    'PI_IP': {'label': 'Pi IP address', 'group': 'General', 'type': 'string', 'default': '', 'effect': 'restart', 'help': 'Optional. Leave blank for auto-detection; used by Pi-hole.'},
    # IoT runtime (read by app.py at startup)
    'service_name': {'label': 'Service name', 'group': 'IoT API', 'type': 'string', 'default': 'ServicePi IoT', 'effect': 'runtime', 'env': 'SERVICE_NAME', 'help': 'Shown in API responses and the dashboard.'},
    'log_level': {'label': 'Log level', 'group': 'IoT API', 'type': 'select', 'choices': ['debug', 'info', 'warning', 'error'], 'default': 'info', 'effect': 'runtime', 'help': 'IoT service log verbosity.'},
    'update_interval': {'label': 'Update interval (seconds)', 'group': 'IoT API', 'type': 'int', 'default': 30, 'min': 5, 'max': 3600, 'effect': 'runtime', 'help': 'Sensor / status polling interval.'},
    'temperature_pin': {'label': 'Temperature sensor pin (BCM)', 'group': 'IoT API', 'type': 'int', 'default': 4, 'min': 0, 'max': 40, 'effect': 'runtime', 'help': 'GPIO pin for the temperature sensor.'},
    'humidity_pin': {'label': 'Humidity sensor pin (BCM)', 'group': 'IoT API', 'type': 'int', 'default': 17, 'min': 0, 'max': 40, 'effect': 'runtime', 'help': 'GPIO pin for the humidity sensor.'},
    'motion_pin': {'label': 'Motion sensor pin (BCM)', 'group': 'IoT API', 'type': 'int', 'default': 18, 'min': 0, 'max': 40, 'effect': 'runtime', 'help': 'GPIO pin for the motion sensor.'},
    'CORS_ORIGINS': {'label': 'Allowed CORS origins', 'group': 'IoT API', 'type': 'string', 'default': 'http://localhost,http://localhost:80,http://127.0.0.1,http://127.0.0.1:80', 'effect': 'restart', 'help': 'Comma-separated origins. Applies after restarting iot-service.'},
    # Pi-hole
    'PIHOLE_DNS': {'label': 'Pi-hole upstream DNS', 'group': 'Pi-hole', 'type': 'string', 'default': '1.1.1.1;1.0.0.1', 'effect': 'restart', 'help': 'Semicolon-separated upstream resolvers.'},
    'PIHOLE_PASSWORD': {'label': 'Pi-hole password', 'group': 'Pi-hole', 'type': 'secret', 'default': '', 'effect': 'restart', 'min_length': 8, 'rotation': 'Rotating this changes the Pi-hole admin password; existing admin sessions are signed out.', 'help': 'Write-only. Leave blank to keep the current value.'},
    # n8n
    'N8N_HOST': {'label': 'n8n host', 'group': 'n8n', 'type': 'string', 'default': 'localhost', 'effect': 'restart', 'help': 'Host used for generated n8n links.'},
    'N8N_WEBHOOK_URL': {'label': 'n8n webhook URL', 'group': 'n8n', 'type': 'url', 'default': 'http://localhost:5678/', 'effect': 'restart', 'help': 'External base URL for webhooks / editor.'},
    'N8N_TIMEZONE': {'label': 'n8n timezone', 'group': 'n8n', 'type': 'string', 'default': 'America/New_York', 'effect': 'restart', 'help': 'Timezone for n8n workflows.'},
    # WordPress
    'WORDPRESS_DB_USER': {'label': 'WordPress DB user', 'group': 'WordPress', 'type': 'string', 'default': 'wordpress', 'effect': 'restart', 'help': 'Database user for WordPress.'},
    'WORDPRESS_DB_NAME': {'label': 'WordPress DB name', 'group': 'WordPress', 'type': 'string', 'default': 'wordpress', 'effect': 'restart', 'help': 'Database name for WordPress.'},
    'WORDPRESS_TABLE_PREFIX': {'label': 'WordPress table prefix', 'group': 'WordPress', 'type': 'string', 'default': 'wp_', 'effect': 'restart', 'pattern': r'^[A-Za-z0-9_]+$', 'help': 'Table prefix, e.g. wp_.'},
    # OpenWebUI / SearXNG
    'OLLAMA_BASE_URL': {'label': 'Ollama base URL', 'group': 'OpenWebUI', 'type': 'url', 'default': 'http://host.docker.internal:11434', 'effect': 'restart', 'help': 'Where Ollama runs, e.g. http://host.docker.internal:11434 or http://ollama:11434.'},
    'OPENWEBUI_SECRET_KEY': {'label': 'OpenWebUI secret key', 'group': 'OpenWebUI', 'type': 'secret', 'default': '', 'effect': 'restart', 'min_length': 16, 'rotation': 'Rotating this invalidates all OpenWebUI sessions and signs every user out.', 'help': 'Write-only. Leave blank to keep the current value.'},
    'ENABLE_RAG_WEB_SEARCH': {'label': 'Enable RAG web search', 'group': 'OpenWebUI', 'type': 'bool', 'default': True, 'effect': 'restart', 'help': 'Let OpenWebUI search the web via SearXNG.'},
    'RAG_WEB_SEARCH_ENGINE': {'label': 'Web search engine', 'group': 'OpenWebUI', 'type': 'select', 'choices': ['searxng', 'duckduckgo', ''], 'default': 'searxng', 'effect': 'restart', 'help': 'Engine OpenWebUI uses for RAG web search.'},
    'SEARXNG_SECRET_KEY': {'label': 'SearXNG secret key', 'group': 'SearXNG', 'type': 'secret', 'default': '', 'effect': 'restart', 'min_length': 16, 'rotation': 'Rotating this invalidates SearXNG sessions and search preferences.', 'help': 'Write-only. Leave blank to keep the current value.'},
    'SEARXNG_BASE_URL': {'label': 'SearXNG base URL', 'group': 'SearXNG', 'type': 'url', 'default': '', 'effect': 'restart', 'help': 'Optional external URL for link generation. Leave blank for auto-detection.'},
    'SEARXNG_QUERY_URL': {'label': 'SearXNG query URL', 'group': 'SearXNG', 'type': 'string', 'default': 'http://searxng:8080/search?q=<query>&format=json', 'effect': 'restart', 'help': 'Internal URL OpenWebUI uses to query SearXNG.'},
    # Security
    'ADMIN_TOKEN': {'label': 'Admin token', 'group': 'Security', 'type': 'secret', 'default': '', 'effect': 'restart', 'min_length': 16, 'rotation': 'Rotating this locks Settings and update API writes until the new token is entered.', 'help': 'Write-only. Required for settings / update API writes once set. Leave blank to keep it.'},
}

GROUPS = []
for _def in SCHEMA.values():
    if _def['group'] not in GROUPS:
        GROUPS.append(_def['group'])


def default_path():
    return Path(os.environ.get('SERVICEPI_SETTINGS_FILE', '/app/config/settings.json'))


def load(path=None):
    p = Path(path) if path else default_path()
    if not p.exists():
        return {}
    try:
        data = json.loads(p.read_text(encoding='utf-8'))
    except (OSError, json.JSONDecodeError):
        return {}
    return data if isinstance(data, dict) else {}


def _coerce(key, value):
    d = SCHEMA[key]
    if d['type'] == 'int':
        if isinstance(value, bool) or not isinstance(value, (int, str)):
            raise ValueError(f'{key} must be an integer')
        try:
            v = int(str(value), 10)
        except ValueError:
            raise ValueError(f'{key} must be an integer') from None
        if 'min' in d and v < d['min']:
            raise ValueError(f'{key} must be >= {d["min"]}')
        if 'max' in d and v > d['max']:
            raise ValueError(f'{key} must be <= {d["max"]}')
        return v
    if d['type'] == 'bool':
        if isinstance(value, bool):
            return value
        if isinstance(value, str) and value.strip().lower() in ('true', '1', 'yes', 'on', 'false', '0', 'no', 'off', ''):
            return value.strip().lower() in ('true', '1', 'yes', 'on')
        raise ValueError(f'{key} must be a boolean')
    if d['type'] == 'secret':
        if not isinstance(value, str) or not value:
            raise ValueError(f'{key} must be a non-empty string')
        if 'min_length' in d and len(value) < d['min_length']:
            raise ValueError(f'{key} must be at least {d["min_length"]} characters')
        return value
    if not isinstance(value, str):
        raise ValueError(f'{key} must be a string')
    if d['type'] == 'select' and value not in d.get('choices', []):
        raise ValueError(f"{key} must be one of: {', '.join(d.get('choices', []))}")
    if d['type'] == 'url' and value and not re.match(r'^https?://[^\s]+$', value):
        raise ValueError(f'{key} must be an http(s) URL')
    if 'pattern' in d and not re.match(d['pattern'], value):
        raise ValueError(f'{key} has an invalid format')
    if key == 'PIHOLE_DNS' and value:
        # Split first, then validate each resolver separately: one regex with
        # a nested quantifier over ';'-separated segments backtracks
        # exponentially on adversarial input (CodeQL py/redos).
        if any(not re.fullmatch(r'[0-9a-fA-F:.]+', part) for part in value.split(';')):
            raise ValueError('PIHOLE_DNS must be semicolon-separated IP addresses')
    return value


def validate_patch(patch):
    """Return (cleaned, errors). Unknown keys and invalid values are rejected.

    Empty / None secret values mean 'keep existing' and are dropped.
    """
    if not isinstance(patch, dict) or not patch:
        return {}, ['Request body must be a non-empty JSON object']
    cleaned, errors = {}, []
    for key, value in patch.items():
        if key not in SCHEMA:
            errors.append(f'Unknown setting: {key}')
            continue
        if SCHEMA[key]['type'] == 'secret' and value in ('', None):
            continue
        try:
            cleaned[key] = _coerce(key, value)
        except ValueError:
            errors.append(f'Invalid value for setting: {key}')
    return cleaned, errors


def save(path, values):
    """Atomic, permission-restricted write. Backs up a previous file first."""
    p = Path(path) if path else default_path()
    p.parent.mkdir(parents=True, exist_ok=True)
    if p.exists():
        os.replace(p, p.with_suffix(p.suffix + '.bak'))
    tmp = p.with_suffix(p.suffix + '.tmp')
    tmp.write_text(json.dumps(values, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)
    os.chmod(p, 0o600)
    return p


def _env_value(key):
    env_name = SCHEMA[key].get('env', key)
    raw = os.environ.get(env_name)
    if raw is None or raw == '':
        return None, None
    try:
        return _coerce(key, raw), 'env'
    except ValueError:
        return raw, 'env'


def effective(key, stored=None):
    stored = load() if stored is None else stored
    if key in stored and stored[key] not in ('', None):
        return stored[key], 'settings'
    value, source = _env_value(key)
    if value is not None:
        return value, source
    return SCHEMA[key]['default'], 'default'


def pending_keys(path=None):
    """Staged restart keys whose stored value differs from the host .env.

    Returns key/label/group/effect only -- never values, especially not
    secret values. Runtime keys are read by the API at startup, so they
    are never pending.
    """
    stored = load(path)
    pending = []
    for key, d in SCHEMA.items():
        if d['effect'] != 'restart' or key not in stored or stored[key] in ('', None):
            continue
        env_name = d.get('env', key)
        env_raw = os.environ.get(env_name)
        if d['type'] == 'bool':
            env_bool = d['default'] if env_raw is None else str(env_raw).strip().lower() in ('true', '1', 'yes', 'on')
            if bool(stored[key]) == env_bool:
                continue
        elif env_raw is None or str(env_raw) != str(stored[key]):
            pass  # differs
        else:
            continue
        pending.append({'key': key, 'env': env_name, 'label': d['label'], 'group': d['group'], 'effect': d['effect']})
    return pending


def public_view(path=None):
    """API-safe view: secrets are never included, only whether one is set."""
    stored = load(path)
    out = {}
    for key, d in SCHEMA.items():
        entry = {'key': key, 'env': d.get('env', key), 'label': d['label'], 'group': d['group'],
                 'type': d['type'], 'effect': d['effect'], 'help': d.get('help', ''),
                 'default': d['default'], 'source': 'default'}
        if 'choices' in d:
            entry['choices'] = d['choices']
        if 'rotation' in d:
            entry['rotation'] = d['rotation']
        if d['type'] == 'secret':
            entry['is_set'] = key in stored or _env_value(key)[0] is not None
            entry['value'] = ''
        else:
            entry['value'], entry['source'] = effective(key, stored)
        out[key] = entry
    pending = pending_keys(path)
    return {'groups': GROUPS, 'settings': out, 'pending': pending, 'pending_count': len(pending),
            'note': 'Runtime settings apply on next iot-service restart. Restart settings are staged here and applied to .env by scripts/apply-settings.sh on the host.'}


def pending_env(path=None):
    """Stored values that differ from the current environment, as .env lines."""
    stored = load(path)
    lines = {}
    for key, value in stored.items():
        if key not in SCHEMA:
            continue
        env_name = SCHEMA[key].get('env', key)
        if SCHEMA[key]['type'] == 'bool':
            value = 'True' if value else 'False'
        if str(os.environ.get(env_name, '')) != str(value):
            lines[env_name] = value
    return lines
