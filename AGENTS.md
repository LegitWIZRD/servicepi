# ServicePi - agent notes

Raspberry Pi Docker stack (nginx proxy, Pi-hole, Portainer, n8n, WordPress, OpenWebUI, SearXNG, IoT API).

## Single entry point

- Install: `sudo scripts/servicepi.sh install [--yes] [--enable-dns] [--metrics]`
- Update: `sudo scripts/servicepi.sh update`
- Uninstall: `sudo scripts/servicepi.sh uninstall [--partial|--full]`
- Pi-hole DNS: `sudo scripts/servicepi.sh enable-dns`
- Diagnose: `sudo scripts/diag.sh` (read-only, one paste)

`install.sh`, `update-pi.sh`, `uninstall.sh` are implementation only. `agent-install.sh` is a shim to `install.sh`. Do not add a second installer.

## Invariants

- Pi-hole DNS `:53` is published only via `docker-compose.pihole-dns.yml` (tracked override). Never hand-edit ports into `docker-compose.yml`; `update-pi.sh` applies the override automatically.
- Host DNS (systemd-resolved / NetworkManager / `/etc/resolv.conf`) is out of scope. Scripts must not disable it.
- HTTPS is per-service: `configs/nginx/proxy/https.conf.template` -> generated `00-https.conf` adds `ssl` listens on every service port. After cert setup, access services over `https://` (plain HTTP on those ports returns 400 by design).
- Pi-hole web password comes from `FTLCONF_webserver_api_password` (v6). `WEBPASSWORD` is ignored.
- Top-level `scripts/*.sh` and `scripts/*.py` must be `100755` in git.

## Checks

- `python3 -m pytest scripts/tests configs/iot/tests -q`
- `shellcheck scripts/*.sh` (must fail the build)
- `docker compose --env-file .env -f docker-compose.yml -f docker-compose.pihole-dns.yml config -q`
- CI (`.github/workflows/ci-cd.yml` validate + test-deployment) must be green before merging.

Docs: `INSTALL.md` for operators, `docs/TAILSCALE_SETUP.md` for HTTPS, `docs/PIHOLE_INTEGRATION.md` for Pi-hole.
