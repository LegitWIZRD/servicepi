#!/usr/bin/env python3
"""ServicePi host metrics collector (run on the HOST, not in a container).

Samples host CPU/memory/disk/load/uptime/temperature plus `docker stats`
and `docker ps -a` for every container, then atomically writes JSON into
the configs/iot bind mount (default: configs/iot/system_metrics.json),
where the iot-service serves it read-only at GET /api/system/metrics.

The iot-service never gets the Docker socket; this script is the only
Docker-aware piece. Run it on a timer (see scripts/systemd/ and
docs/METRICS.md). All subprocess calls carry explicit timeouts.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

DOCKER_TIMEOUT = 10


def parse_cpu_times(line):
    """'cpu  100 0 50 ...' -> (idle, total) ticks."""
    parts = line.split()
    values = [int(x) for x in parts[1:]]
    idle = values[3] + (values[4] if len(values) > 4 else 0)
    return idle, sum(values)


def cpu_percent(prev, curr):
    """Percent busy between two /proc/stat 'cpu' samples; None if degenerate."""
    if prev is None or curr is None or curr[1] <= prev[1]:
        return None
    return round((1 - (curr[0] - prev[0]) / (curr[1] - prev[1])) * 100, 1)


def parse_meminfo(text):
    info = {}
    for line in text.splitlines():
        key, _, rest = line.partition(':')
        try:
            info[key.strip()] = int(rest.split()[0])
        except (IndexError, ValueError):
            pass
    total = info.get('MemTotal', 0)
    avail = info.get('MemAvailable', 0)
    return {'total_kb': total, 'available_kb': avail,
            'used_percent': round((total - avail) * 100 / total, 1) if total else None}


def parse_stats_record(text):
    """One `docker stats --format {{json .}}` line -> dict, or None."""
    try:
        return json.loads(text)
    except (TypeError, ValueError):
        return None


def collect_containers(runner=None):
    """Merge docker stats (live CPU/mem) with docker ps -a (restarts/state).

    `runner(argv) -> str` returns stdout or raises; injected in tests.
    Returns (containers, error) -- error is None on success, else a short
    message. Never raises for a missing/broken Docker CLI.
    """
    if runner is None:
        def runner(argv):
            return subprocess.run(argv, capture_output=True, text=True,
                                 timeout=DOCKER_TIMEOUT, check=True).stdout
    try:
        stats_out = runner(['docker', 'stats', '--no-stream', '--format', '{{json .}}'])
        ps_out = runner(['docker', 'ps', '-a', '--format', '{{json .}}'])
    except Exception as exc:  # FileNotFoundError, TimeoutExpired, CalledProcessError
        return [], f'docker unavailable: {type(exc).__name__}'
    containers = {}
    for line in ps_out.splitlines():
        rec = parse_stats_record(line)
        if not rec:
            continue
        name = (rec.get('Names') or rec.get('Name') or '').lstrip('/')
        if not name:
            continue
        try:
            started = rec.get('StartedAt')
            uptime_s = max(0.0, time.time() - _parse_rfc3339(started)) if started else None
        except Exception:
            uptime_s = None
        containers[name] = {'name': name, 'container_id': rec.get('ID'),
                           'image': rec.get('Image'), 'state': rec.get('State'),
                           'status': rec.get('Status'), 'started_at': started,
                           'uptime_seconds': round(uptime_s, 1) if uptime_s is not None else None,
                           'restarts': None, 'cpu_percent': None, 'mem_usage': None, 'mem_percent': None}
    for name, entry in containers.items():
        try:
            entry['restarts'] = int(runner(['docker', 'inspect', '--format', '{{.RestartCount}}', name]).strip())
        except Exception:
            entry['restarts'] = None
    for line in stats_out.splitlines():
        rec = parse_stats_record(line)
        if not rec:
            continue
        name = (rec.get('Name') or '').lstrip('/')
        if name in containers:
            containers[name].update({'cpu_percent': _pct(rec.get('CPUPerc')),
                                     'mem_usage': rec.get('MemUsage'),
                                     'mem_percent': _pct(rec.get('MemPerc'))})
    return list(containers.values()), None


def _pct(value):
    try:
        return round(float(str(value).rstrip('%')), 1)
    except (TypeError, ValueError):
        return None


def _parse_rfc3339(value):
    from datetime import datetime, timezone
    return datetime.fromisoformat(str(value).replace('Z', '+00:00')).astimezone(timezone.utc).timestamp()


def host_metrics():
    host = {'timestamp': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'cpu_percent': None, 'mem_percent': None, 'disk_percent': None,
            'disk_used_gb': None, 'disk_total_gb': None, 'load_average': None,
            'uptime_seconds': None, 'temperature_c': None}
    try:
        first = parse_cpu_times(Path('/proc/stat').read_text().splitlines()[0])
        time.sleep(0.2)
        host['cpu_percent'] = cpu_percent(first, parse_cpu_times(Path('/proc/stat').read_text().splitlines()[0]))
    except Exception:
        pass
    try:
        host['mem_percent'] = parse_meminfo(Path('/proc/meminfo').read_text())['used_percent']
    except Exception:
        pass
    try:
        usage = shutil.disk_usage('/')
        host['disk_percent'] = round(usage.used * 100 / usage.total, 1)
        host['disk_used_gb'] = round(usage.used / 2**30, 1)
        host['disk_total_gb'] = round(usage.total / 2**30, 1)
    except Exception:
        pass
    try:
        host['load_average'] = [round(v, 2) for v in os.getloadavg()]
        host['uptime_seconds'] = round(float(Path('/proc/uptime').read_text().split()[0]), 1)
    except Exception:
        pass
    try:
        for zone in sorted(Path('/sys/class/thermal').glob('thermal_zone*')):
            temp = int((zone / 'temp').read_text().strip()) / 1000.0
            if 0 < temp < 120:
                host['temperature_c'] = round(temp, 1)
                break
    except Exception:
        pass
    return host


def build_payload(output_host=None):
    containers, docker_error = collect_containers()
    payload = {'host': host_metrics(), 'containers': containers}
    if docker_error:
        payload['docker_error'] = docker_error
    return payload


def write_atomic(path, payload):
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(p.suffix + '.tmp')
    tmp.write_text(json.dumps(payload, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    os.chmod(tmp, 0o644)
    os.replace(tmp, p)


def main(argv=None):
    parser = argparse.ArgumentParser(description='Collect ServicePi host metrics.')
    parser.add_argument('--output', default='configs/iot/system_metrics.json',
                        help='JSON file to write (default: configs/iot/system_metrics.json)')
    args = parser.parse_args(argv)
    payload = build_payload()
    write_atomic(args.output, payload)
    return 0


if __name__ == '__main__':
    sys.exit(main())
