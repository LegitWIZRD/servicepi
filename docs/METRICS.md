# Host metrics collector

The Unified dashboard shows host and per-container CPU/memory from
`GET /api/system/metrics`. The iot-service has no Docker socket and no
host access, so a **host-side collector** writes JSON into the
`configs/iot` bind mount and the API serves it read-only.

## Install (opt-in)

- `scripts/install.sh` asks once, interactively only.
- `SERVICEPI_METRICS=1 sudo scripts/install-metrics.sh [install-dir]` (or `--yes`).
- `SERVICEPI_METRICS=1 sudo scripts/agent-install.sh` for unattended installs.
- `sudo scripts/update-pi.sh` with `SERVICEPI_METRICS=1` installs/refreshes it;
  otherwise updates only refresh it if the timer is already enabled.

## Remove

```sh
sudo scripts/uninstall-metrics.sh [--purge-data] [install-dir]
```

Stops the timer and removes the systemd units. `--purge-data` also
deletes the last `configs/iot/system_metrics.json`. Full uninstall
(`scripts/uninstall.sh`) removes the collector too.

## How it works

`scripts/collect-metrics.py` runs every 30 seconds via
`servicepi-metrics.timer` (templates in `scripts/systemd/`), sampling
`/proc/stat`, `/proc/meminfo`, disk, load, uptime and thermal zones, plus
`docker stats --no-stream` and `docker ps -a` (with 10s timeouts), then
atically writes `configs/iot/system_metrics.json` (0644).

Payload: `{timestamp, host: {cpu_percent, mem_percent, disk_percent,
disk_used_gb, disk_total_gb, load_average, uptime_seconds,
temperature_c}, containers: [{name, container_id, image, state, status,
started_at, uptime_seconds, restarts, cpu_percent, mem_usage,
mem_percent}], docker_error?}`. Restart counts come from a bounded `docker inspect` pass (10s timeout
per call); on failure they are `null` and the dashboard renders `—`.

Until the first collection runs, the endpoint returns 503 and the
dashboard shows HTTP status only with a “metrics not reporting” banner.
