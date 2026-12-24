# Security review — 2026-12-24

Scope: whole repo at `main` (0fad872) — compose, nginx proxy/HTTPS template,
IoT Flask API, dashboard JS, install/update scripts, CI. No live Pi was
accessed; findings are code review only.

## Fixed in this branch

| # | Finding | Fix |
|---|---------|-----|
| 1 | Pi-hole default password `servicepi` in compose fallback | `PIHOLE_PASSWORD` now required (`:?`) — compose fails loudly if unset |
| 2 | `SEARXNG_SECRET_KEY` / `OPENWEBUI_SECRET_KEY` insecure/empty defaults | Required via `?` (CI supplies test-only values) |
| 3 | Flask CORS fallback `*` + `supports_credentials=True` | Default is an explicit localhost origin list; credentials only when origins are explicit |
| 4 | nginx `:8080` (HTTP and HTTPS) emitted `Access-Control-Allow-Origin: *` | Removed; CORS is Flask-only via `CORS_ORIGINS` |
| 5 | Unauthenticated mutations: `POST /api/sensors/data`, `PUT /api/devices/<id>`, `POST /api/system/communicate` | Require `ADMIN_TOKEN` Bearer when configured (back-compat when unset — set it) |
| 6 | Admin token persisted in `localStorage` (survives tab close, XSS-exposed) | Moved to `sessionStorage` |
| 7 | `update-pi.sh`: `git reset --hard origin/main` destroyed local edits (this was the Pi-hole port reset), `docker system prune -f`, v1-only `docker-compose`, `grep Exit` health check | Stash/pull --ff-only, dangling-only prune, `docker compose` with fallback, poll `/health`, Pi-hole DNS as tracked override (see below) |
| 8 | `configparser` pip package shadowing stdlib | Removed from requirements |

## Still open — decide / accept explicitly

1. **Portainer mounts `docker.sock` rw and is published on `:9000` (HTTP).**
   Socket access is host-root equivalent. Anyone on the LAN who reaches a
   fresh Portainer can claim the first admin account. Mitigations: set a
   strong Portainer password immediately, and prefer Tailscale-only access
   (`tailscale serve`) over LAN publication. Do not forward this port.
2. **All LAN services are plain HTTP.** Tailscale HTTPS template exists but
   is opt-in (`scripts/setup-tailscale-certs.sh`). On untrusted networks
   use Tailscale only; no port-forwarding anywhere.
3. **Floating `:latest` tags** on every image (nginx, pihole, n8n, WP,
   OpenWebUI, SearXNG, MySQL). `docker-compose pull` on the daily timer
   silently changes behavior. The existing `container-version-check`
   workflow reports, it does not pin. Next step: pin to a verified tag and
   let Dependabot open PRs instead of auto-pulling.
4. **`POST /api/system/update` only authenticates, it never updates.** It
   returns 202 "run update-pi.sh on the host" — by design (a container
   must not run host updates). The dashboard now surfaces that note and
   re-enables its button. Real one-click updates need a host-side systemd
   socket-activated helper; out of scope here, see FEATURE_ROADMAP.
5. **No authentication on the dashboard itself** (static nginx) or on
   WordPress/N8N/OpenWebUI beyond each app's own login. Acceptable for a
   single-user LAN/Tailscale box only.
6. **Flask dev server** (`app.run`) in production for the IoT API. Works,
   but run behind a WSGI server (gunicorn) for real deployments.
7. **CI** runs `actions/checkout@v7`, Trivy `aquasecurity/trivy-action@master`
   (unpinned), and integration tests against `latest` images. Pin actions
   to SHAs for the security-scan job.
8. **Backups include `.env`** (`cp -r /opt/servicepi`). Keep
   `/opt/servicepi-backups` root-only and prune old copies (currently
   unbounded).
9. Repo settings (seen via API): secret scanning enabled, but push
   protection and validity checks disabled. Enable push protection.

## Verified not vulnerable (this pass)

- Update endpoint uses constant-time `secrets.compare_digest`, requires
  `ADMIN_TOKEN`, and fails closed (401) when it is unset.
- No `eval`/`shell=True`/`subprocess` in Python; no user input reaches a
  shell in the API. Dashboard `innerHTML` uses only static strings.
- `.env` is gitignored; no real secrets found in the tree.
- IoT container runs as non-root `iotuser`; SearXNG drops all caps.
