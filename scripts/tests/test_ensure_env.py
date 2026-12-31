"""Regression tests for scripts/ensure-env.sh and its callers.

The bug: install.sh / update-pi.sh ran docker compose before .env
existed, and docker-compose.yml requires five ${VAR:?} secrets. These
tests pin the provisioning behaviour and the call ordering. Stdlib only.
"""
import os, re, shutil, stat, subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / 'scripts' / 'ensure-env.sh'
REQUIRED = ['PIHOLE_PASSWORD', 'WORDPRESS_DB_PASSWORD', 'WORDPRESS_DB_ROOT_PASSWORD', 'OPENWEBUI_SECRET_KEY', 'SEARXNG_SECRET_KEY']

def parse_env(path):
    out = {}
    for line in Path(path).read_text().splitlines():
        if '=' in line and not line.lstrip().startswith('#'):
            key, value = line.split('=', 1)
            out[key.strip()] = value.strip().strip(chr(34) + chr(39))
    return out

def make_dir(tmp_path, env_text=None):
    shutil.copy(REPO / '.env.example', tmp_path / '.env.example')
    if env_text is not None:
        (tmp_path / '.env').write_text(env_text)
    return tmp_path

def run_ensure(directory, **env_overrides):
    env = dict(os.environ)
    for key in ('SERVICEPI_TZ', 'SERVICEPI_PI_IP', 'SERVICEPI_OLLAMA_URL'):
        env.pop(key, None)
    env.update(env_overrides)
    return subprocess.run(['bash', str(SCRIPT), str(directory)], capture_output=True, text=True, env=env)

def test_fresh_install_generates_all_required_secrets(tmp_path):
    d = make_dir(tmp_path)
    result = run_ensure(d)
    assert result.returncode == 0, result.stderr
    values = parse_env(d / '.env')
    for key in REQUIRED + ['ADMIN_TOKEN']:
        assert values.get(key), f'{key} was not generated'
    assert len({values[k] for k in REQUIRED}) == len(REQUIRED), 'secrets must be unique'
    assert stat.S_IMODE((d / '.env').stat().st_mode) == 0o600
    for key in REQUIRED + ['ADMIN_TOKEN']:
        assert values[key] not in result.stdout + result.stderr

def test_second_run_is_idempotent(tmp_path):
    d = make_dir(tmp_path)
    assert run_ensure(d).returncode == 0
    before = (d / '.env').read_bytes()
    assert run_ensure(d).returncode == 0
    assert (d / '.env').read_bytes() == before

def test_existing_values_preserved_and_only_empty_backfilled(tmp_path):
    text = (REPO / '.env.example').read_text()
    text = text.replace('PIHOLE_PASSWORD=', 'PIHOLE_PASSWORD=my-real-pihole-pw-123', 1)
    text = text.replace('WORDPRESS_DB_PASSWORD=', 'WORDPRESS_DB_PASSWORD=keep-this-12345', 1)
    d = make_dir(tmp_path, env_text=text)
    assert run_ensure(d).returncode == 0
    values = parse_env(d / '.env')
    assert values['PIHOLE_PASSWORD'] == 'my-real-pihole-pw-123'
    assert values['WORDPRESS_DB_PASSWORD'] == 'keep-this-12345'
    assert values['WORDPRESS_DB_ROOT_PASSWORD']
    assert values.get('ADMIN_TOKEN', '') == ''

def test_placeholder_values_are_regenerated(tmp_path):
    text = (REPO / '.env.example').read_text()
    text = text.replace('PIHOLE_PASSWORD=', 'PIHOLE_PASSWORD=servicepi', 1)
    text = text.replace('WORDPRESS_DB_PASSWORD=', 'WORDPRESS_DB_PASSWORD=CHANGEME_INSECURE_DEFAULT', 1)
    d = make_dir(tmp_path, env_text=text)
    assert run_ensure(d).returncode == 0
    values = parse_env(d / '.env')
    assert values['PIHOLE_PASSWORD'] not in ('servicepi', '')
    assert values['WORDPRESS_DB_PASSWORD'] not in ('CHANGEME_INSECURE_DEFAULT', '')

def test_missing_keys_are_appended(tmp_path):
    d = make_dir(tmp_path, env_text='TZ=Europe/London\n')
    assert run_ensure(d).returncode == 0
    values = parse_env(d / '.env')
    assert all(values.get(k) for k in REQUIRED)
    assert values['TZ'] == 'Europe/London'

def test_overrides_win_on_fresh_install_only(tmp_path):
    d = make_dir(tmp_path)
    assert run_ensure(d, SERVICEPI_TZ='America/Chicago', SERVICEPI_PI_IP='192.0.2.10').returncode == 0
    values = parse_env(d / '.env')
    assert values['TZ'] == 'America/Chicago'
    assert values['PI_IP'] == '192.0.2.10'
    assert run_ensure(d, SERVICEPI_TZ='Asia/Tokyo').returncode == 0
    assert parse_env(d / '.env')['TZ'] == 'America/Chicago'

def test_missing_template_fails_loudly(tmp_path):
    assert run_ensure(tmp_path).returncode != 0

def test_compose_required_vars_are_covered_by_ensure_env():
    compose = (REPO / 'docker-compose.yml').read_text()
    required = set(re.findall(r'\$\{([A-Z_]+):\?[^}]*\}', compose))
    assert required, 'expected ${VAR:?} requirements in docker-compose.yml'
    match = re.search(r"REQUIRED = \[([^\]]+)\]", SCRIPT.read_text())
    assert match, 'ensure-env.sh must declare REQUIRED'
    declared = set(re.findall(chr(39) + '([A-Z_]+)' + chr(39), match.group(1)))
    assert required <= declared, f'compose requires {sorted(required - declared)} but ensure-env does not generate them'
    assert required <= set(parse_env(REPO / '.env.example')), 'every required var must have a .env.example entry'

def test_install_provisions_env_before_deploy():
    text = (REPO / 'scripts/install.sh').read_text()
    assert text.index('ensure-env.sh') < text.index('up -d')
    assert 'config -q' in text
    assert text.index('config -q') < text.index('up -d')

def test_update_provisions_and_validates_before_down():
    text = (REPO / 'scripts/update-pi.sh').read_text()
    assert '--env-file .env' in text
    assert text.index('ensure_env') < text.index(') down')
    assert text.index('config -q') < text.index(') down')
    assert 'stash_ref_before' in text, 'failed pulls must restore the stash (incl. .env)'

def test_install_provisions_env_before_deploy():
    text = (REPO / 'scripts/install.sh').read_text()
    assert text.index('ensure-env.sh') < text.index('Initial deployment')
    shim = (REPO / 'scripts/agent-install.sh').read_text()
    assert 'install.sh' in shim

