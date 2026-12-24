# Feature roadmap — media server & budgeting

Draft for discussion, not a commitment. Both ideas fit ServicePi only if
they stay *proxied, LAN/Tailscale-only, and profile-gated* — the current
stack works because everything is one `docker compose up -d` and the
dashboard is a thin link/health grid.

## 1. Home media server (Jellyfin first)

- **Why Jellyfin over Plex:** open-source, no account required, no
  transcoding DRM headaches; Plex is fine too but needs an account and
  Plex Pass for hardware transcoding.
- **Where:** Pi 5 + NVMe (already the storage story in
  `scripts/setup-nvme-storage.sh`). Direct-play first; transcode only as
  fallback. Keep the media library on the NVMe mount, not in a Docker
  volume.
- **Shape (same pattern as Pi-hole DNS):** `services/jellyfin.yml` profile
  override + nginx `:8096` proxy block + a `jellyfin` entry in the
  dashboard card grid and in `service_checks()` (`http://jellyfin:8096/health`).
  Nothing publishes until the override is applied, so a base install is
  unchanged.
- **Open questions:** (a) Jellyfin on this Pi, or on the Mac Mini (more
  CPU, already runs Open WebUI)? (b) Remote access via Tailscale only?
  (c) Want metadata/download automation (Sonarr/Radarr) or just play?

## 2. Budgeting — do not merge into ServicePi

- The Django budget app (`budget-django`, SQLite, Django auth, Amex/Chase
  CSV import, recurring detection) is a separate, working app with its own
  deployment story (Mac Mini + `tailscale serve`). Financial data should
  not flow through the unauthenticated IoT API or this repo.
- **Integration is a link, not a merge:** ServicePi gains an optional
  `BUDGET_URL` env var; when set, the dashboard renders a Budget card that
  links out and (optionally) health-checks `GET $BUDGET_URL/health` with
  no credentials and no data. That's it.
- If ServicePi ever needs a shared identity story, that's a separate
  project (OIDC), not a shared password.

## 3. Smaller wins worth doing next

1. **Host-side update helper:** systemd socket-activated unit that the
   IoT API calls over a Unix socket after token auth, so "Update System"
   actually runs `update-pi.sh` instead of returning 202.
2. **Pin images:** replace `:latest` with verified tags; let Dependabot
   propose bumps (it is already enabled).
3. **Real healthchecks** for pihole/n8n/wordpress/openwebui/searxng in
   compose, and `depends_on: condition: service_healthy` for the proxy
   only where it cannot deadlock startup.
4. **Alerts:** when `/api/services/status` reports a service down for
   >5 min, n8n workflow (already in the stack) posts to a channel — the
   dashboard stops being the only way to notice an outage.
