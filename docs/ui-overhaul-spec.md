# ServicePi UI Overhaul - Agreed Spec

Status: agreed in grill rounds 1-2. Tracked by umbrella issue #163; children #160 (settings), #161 (theme), #162 (dashboard). This PR is spec + prototypes only - it uses `Refs`, never `Fixes`.

## 1. Settings safety (#160)

Settings stay staged: UI -> `configs/iot/settings.json` -> host `scripts/apply-settings.sh --restart` (backs up `.env`, chmod 600, recreates stack). No container writes `.env`; no Docker socket mount, ever. `ADMIN_TOKEN` bearer is the only credential; stage-saves are gated when it is set.

Safe, restart-staged allowlist: `TZ`, `PI_IP`, `PIHOLE_DNS`, `PIHOLE_PASSWORD`, `N8N_*`, `OLLAMA_BASE_URL`, `ENABLE_RAG_WEB_SEARCH`, `RAG_WEB_SEARCH_ENGINE`, `SEARXNG_*`, `OPENWEBUI_SECRET_KEY`, `CORS_ORIGINS`, `ADMIN_TOKEN`. Runtime keys unchanged.

Removed from the UI: `COMPOSE_PROJECT_NAME` (creates a new stack), `API_PORT` (hardcoded 8080 in compose), `ENABLE_WORDPRESS` (doc-only no-op), `WORDPRESS_DB_PASSWORD` / `WORDPRESS_DB_ROOT_PASSWORD` (staging to `.env` does nothing on an existing DB volume).

Secrets stay write-only/masked, with a Generate button and a one-time reveal before save, masked forever after. Each secret carries a rotation-effect note (e.g. OpenWebUI/SearXNG secret rotation invalidates sessions; `ADMIN_TOKEN` rotation locks Settings until re-entered). `GET /api/settings` gains a `pending` list - keys + effect only, never secret values - surfaced as a banner in `settings.html`.

## 2. Shared theme (#161)

`configs/web/assets/theme.css` + `theme.js`: vanilla, CSS variables, `data-theme` on `<html>`, `localStorage` key `servicepi-theme`, `prefers-color-scheme` default, early inline snippet to avoid flash. Scope: the two ServicePi-owned pages only (`configs/web/index.html`, `configs/web/settings.html`). CDN allowed for external libraries.

## 3. Dashboard prototypes (#162)

Branch `prototype/dashboard-variants`, file `configs/web/prototypes/dashboard.html`. One route, five radically different variants via `?variant=1..5` + floating switcher (arrows / Left-Right keys, shareable URL). Mock data, clearly labeled PROTOTYPE. All variants use the shared theme tokens and have a working light/dark toggle.

| # | Variant | Shape |
|---|---|---|
| 1 | Mission Control | Health hero + host gauges, service card grid |
| 2 | Launchpad | Big app tiles + navigable Launch / Stack / System / Sensors panes |
| 3 | Ops River | History chart, per-service swimlanes, chronological event feed |
| 4 | Ops Console | Dense monospace tables, chart, raw log |
| 5 | Ambient Glance | Wall-display hero numbers only |

## 4. Metrics backend (blocks a real dashboard, #162 Phase 2)

The iot container sees neither host stats nor Docker. A host-side collector samples host CPU / memory / disk / temperature / uptime / load and `docker stats` per container (CPU, memory, restarts, image, started-at), writing JSON into the bind-mounted `configs/iot/` directory. The API serves it read-only. No Docker socket mount, no Portainer API proxy.

## 5. Process

Draft spec/prototype PR: `Refs #160 #161 #162 #163`. Implementation PRs per child issue use `Fixes`. The prototype stays on its throwaway branch as the primary source; `main` keeps only the validated winner.
