import json
import os
from pathlib import Path

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_app import load_app


def _client(tmp_path, monkeypatch, **env):
    monkeypatch.setenv('SERVICEPI_SETTINGS_FILE', str(tmp_path / 'settings.json'))
    monkeypatch.delenv('ADMIN_TOKEN', raising=False)
    mod = load_app(API_PORT='18080', SERVICEPI_SETTINGS_FILE=str(tmp_path / 'settings.json'), **env)
    return mod.app.test_client(), tmp_path / 'settings.json'


def test_get_settings_masks_secrets(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch, PIHOLE_PASSWORD='super-secret-value')
    body = c.get('/api/settings').json
    assert body['settings']['PIHOLE_PASSWORD']['value'] == ''
    assert body['settings']['PIHOLE_PASSWORD']['is_set'] is True
    assert 'super-secret-value' not in json.dumps(body)
    assert body['settings']['TZ']['value'] == 'America/New_York'


def test_put_rejects_unknown_and_invalid(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch)
    assert c.put('/api/settings', json={'NOPE': 1}).status_code == 400
    assert c.put('/api/settings', json={'update_interval': 1}).status_code == 400
    assert c.put('/api/settings', json={'log_level': 'shouty'}).status_code == 400
    assert c.put('/api/settings', json={}).status_code == 400


def test_put_persists_runtime_settings_0600(tmp_path, monkeypatch):
    c, path = _client(tmp_path, monkeypatch)
    r = c.put('/api/settings', json={'service_name': 'My Pi', 'update_interval': 60})
    assert r.status_code == 200 and r.json['saved'] is True
    assert r.json['requires_restart'] == []
    data = json.loads(path.read_text())
    assert data == {'service_name': 'My Pi', 'update_interval': 60}
    assert oct(path.stat().st_mode & 0o777) == '0o600'


def test_put_restart_keys_reported(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch)
    r = c.put('/api/settings', json={'PIHOLE_DNS': '9.9.9.9;149.112.112.112'})
    assert r.json['requires_restart'] == ['PIHOLE_DNS']


def test_put_requires_token_when_configured(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch, ADMIN_TOKEN='s3cret')
    assert c.put('/api/settings', json={'update_interval': 60}).status_code == 401
    r = c.put('/api/settings', json={'update_interval': 60}, headers={'Authorization': 'Bearer s3cret'})
    assert r.status_code == 200


def test_empty_secret_keeps_existing_and_new_secret_not_returned(tmp_path, monkeypatch):
    c, path = _client(tmp_path, monkeypatch)
    c.put('/api/settings', json={'PIHOLE_PASSWORD': 'new-password-123'})
    r = c.put('/api/settings', json={'PIHOLE_PASSWORD': ''})
    assert json.loads(path.read_text())['PIHOLE_PASSWORD'] == 'new-password-123'
    assert 'new-password-123' not in json.dumps(r.json)


def test_export_requires_configured_token(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch)
    assert c.get('/api/settings/export').status_code == 401
    c2, _ = _client(tmp_path, monkeypatch, ADMIN_TOKEN='s3cret')
    assert c2.get('/api/settings/export').status_code == 401
    r = c2.get('/api/settings/export', headers={'Authorization': 'Bearer s3cret'})
    assert r.status_code == 200


def test_pihole_dns_rejects_malformed_and_pathological(tmp_path, monkeypatch):
    c, _ = _client(tmp_path, monkeypatch)
    assert c.put('/api/settings', json={'PIHOLE_DNS': '1.1.1.1;;1.0.0.1'}).status_code == 400
    assert c.put('/api/settings', json={'PIHOLE_DNS': 'not-an-ip'}).status_code == 400
    # Pathological input that backtracked the old nested-quantifier regex.
    assert c.put('/api/settings', json={'PIHOLE_DNS': '.;' * 2000 + '!'}).status_code == 400
