import importlib.util
import json
from pathlib import Path


def load_collector():
    spec = importlib.util.spec_from_file_location('collect_metrics', Path(__file__).resolve().parents[3] / 'scripts' / 'collect-metrics.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


PS_LINE = json.dumps({'ID': 'abc123', 'Names': '/servicepi-pihole', 'Image': 'pihole/pihole:latest', 'State': 'running', 'Status': 'Up 6 days', 'StartedAt': '2026-12-20T12:00:00Z'})
STATS_LINE = json.dumps({'Name': 'servicepi-pihole', 'CPUPerc': '3.10%', 'MemUsage': '48MiB / 4GiB', 'MemPerc': '1.20%'})


def test_parse_cpu_times_and_percent():
    mod = load_collector()
    assert mod.parse_cpu_times('cpu  100 0 50 800 50 0 0 0') == (850, 1000)
    assert mod.cpu_percent((850, 1000), (950, 1100)) == 0.0
    assert mod.cpu_percent((850, 1000), (1000, 1200)) == 25.0
    assert mod.cpu_percent(None, (1, 2)) is None


def test_parse_meminfo():
    mod = load_collector()
    info = mod.parse_meminfo('MemTotal:       4000000 kB\nMemAvailable:   1000000 kB\n')
    assert info['used_percent'] == 75.0


def test_collect_containers_merges_ps_stats_and_inspect():
    mod = load_collector()
    def fake_runner(argv):
        if argv[1] == 'stats':
            return STATS_LINE + '\n'
        if argv[1] == 'ps':
            return PS_LINE + '\n'
        if argv[1] == 'inspect':
            return '2\n'
        raise AssertionError(argv)
    containers, error = mod.collect_containers(runner=fake_runner)
    assert error is None and len(containers) == 1
    c = containers[0]
    assert c['name'] == 'servicepi-pihole'
    assert c['cpu_percent'] == 3.1 and c['mem_percent'] == 1.2
    assert c['mem_usage'] == '48MiB / 4GiB' and c['restarts'] == 2
    assert c['state'] == 'running' and c['uptime_seconds'] > 0


def test_collect_containers_docker_missing_is_not_fatal():
    mod = load_collector()
    def boom(argv):
        raise FileNotFoundError('docker')
    containers, error = mod.collect_containers(runner=boom)
    assert containers == [] and 'FileNotFoundError' in error

def test_write_atomic_roundtrip(tmp_path):
    mod = load_collector()
    out = tmp_path / 'system_metrics.json'
    mod.write_atomic(out, {'host': {'cpu_percent': 1.0}})
    assert json.loads(out.read_text()) == {'host': {'cpu_percent': 1.0}}
    assert not Path(str(out) + '.tmp').exists()
