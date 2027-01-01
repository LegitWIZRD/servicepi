import importlib.util
from datetime import timedelta
from pathlib import Path

import pytest
import requests


def load_app(monkeypatch=None, **env):
    import os
    for k, v in env.items():
        os.environ[k] = v
    spec = importlib.util.spec_from_file_location(
        'iot_app_under_test', Path(__file__).resolve().parents[1] / 'app.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class FakeResp:
    def __init__(self, status_code):
        self.status_code = status_code
        self.elapsed = timedelta(milliseconds=12)


class FakeSession:
    trust_env = True
    def __init__(self, behaviour):
        self.behaviour = behaviour
        self.calls = []
        self.redirect_flags = []
    def get(self, url, timeout=None, allow_redirects=True):
        self.calls.append(url)
        self.redirect_flags.append(allow_redirects)
        if self.behaviour == 'conn':
            raise requests.exceptions.ConnectionError('refused')
        if self.behaviour == 'timeout':
            raise requests.exceptions.Timeout('slow')
        if self.behaviour == 'redirect':
            # WordPress 301s plain-HTTP probes to its HTTPS site URL.
            return FakeResp(301)
        return FakeResp(200)


# The route builds requests.Session() itself; patching requests.Session in
# this test module replaces it for the duration of the test.
@pytest.fixture()
def fake_session_factory(monkeypatch):
    def make(behaviour):
        session = FakeSession(behaviour)
        monkeypatch.setattr(requests, 'Session', lambda: session)
        return session
    return make


def test_status_all_running_and_self_check_uses_api_port(fake_session_factory):
    session = fake_session_factory('ok')
    mod = load_app(API_PORT='18080')
    resp = mod.app.test_client().get('/api/services/status')
    assert resp.status_code == 200
    assert resp.headers['Cache-Control'] == 'no-store'
    assert session.trust_env is False
    assert all(v['status'] == 'running' for v in resp.json['services'].values())
    assert 'http://127.0.0.1:18080/health' in session.calls
    assert 'http://localhost:8080/health' not in session.calls


def test_status_down_and_timeout(fake_session_factory):
    fake_session_factory('conn')
    mod = load_app(API_PORT='18080')
    body = mod.app.test_client().get('/api/services/status').json
    assert set(body['services']) == {'nginx', 'portainer', 'iot-api', 'pihole', 'n8n', 'wordpress', 'openwebui', 'searxng'}
    assert all(v['status'] == 'down' for v in body['services'].values())

    fake_session_factory('timeout')
    body = mod.app.test_client().get('/api/services/status').json
    assert all(v['status'] == 'timeout' for v in body['services'].values())


def test_status_redirect_counts_as_running_and_redirects_not_followed(fake_session_factory):
    session = fake_session_factory('redirect')
    mod = load_app(API_PORT='18080')
    body = mod.app.test_client().get('/api/services/status').json
    assert all(v['status'] == 'running' for v in body['services'].values())
    assert session.redirect_flags, 'expected at least one probe call'
    assert all(flag is False for flag in session.redirect_flags)


def test_update_requires_token_when_configured():
    mod = load_app(API_PORT='18080', ADMIN_TOKEN='s3cret')
    c = mod.app.test_client()
    assert c.post('/api/system/update', json={}).status_code == 401
    assert c.post('/api/system/update', json={}, headers={'Authorization': 'Bearer wrong'}).status_code == 401
    r = c.post('/api/system/update', json={}, headers={'Authorization': 'Bearer s3cret'})
    assert r.status_code == 202 and r.json['status'] == 'accepted'


def test_system_metrics_503_when_no_collector_file(tmp_path, monkeypatch):
    monkeypatch.setenv('SERVICEPI_METRICS_FILE', str(tmp_path / 'missing.json'))
    mod = load_app(API_PORT='18080')
    r = mod.app.test_client().get('/api/system/metrics')
    assert r.status_code == 503 and 'not yet collected' in r.json['error']


def test_system_metrics_serves_collector_file(tmp_path, monkeypatch):
    payload = {'host': {'cpu_percent': 12.5, 'mem_percent': 40.0}, 'containers': [{'name': 'servicepi-pihole', 'cpu_percent': 3.1, 'restarts': 2}]}
    metrics_file = tmp_path / 'system_metrics.json'
    metrics_file.write_text('\n'.join(['{', '  "host": {"cpu_percent": 12.5, "mem_percent": 40.0},', '  "containers": [{"name": "servicepi-pihole", "cpu_percent": 3.1, "restarts": 2}]', '}']) + '\n')
    monkeypatch.setenv('SERVICEPI_METRICS_FILE', str(metrics_file))
    mod = load_app(API_PORT='18080')
    r = mod.app.test_client().get('/api/system/metrics')
    assert r.status_code == 200 and r.headers['Cache-Control'] == 'no-store'
    assert r.json['host']['cpu_percent'] == 12.5
    assert r.json['containers'][0]['restarts'] == 2
    assert payload['containers'][0]['name'] == 'servicepi-pihole'


def test_update_unconfigured_is_401():
    import os
    os.environ.pop('ADMIN_TOKEN', None)
    mod = load_app(API_PORT='18080')
    assert mod.app.test_client().post('/api/system/update', json={}).status_code == 401


def test_write_endpoints_require_token_when_configured():
    mod = load_app(API_PORT='18080', ADMIN_TOKEN='s3cret')
    c = mod.app.test_client()
    assert c.post('/api/sensors/data', json={'sensor_type': 'temperature_sensor', 'value': 1}).status_code == 401
    r = c.post('/api/sensors/data', json={'sensor_type': 'temperature_sensor', 'value': 21}, headers={'Authorization': 'Bearer s3cret'})
    assert r.status_code == 201
