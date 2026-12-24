# Settings page

Open `http://<pi-ip>/settings.html` (linked from the dashboard header).

| Badge | Meaning |
|---|---|
| `runtime` | Saved to `configs/iot/settings.json` and read by the IoT service on its next restart. No `.env` change needed. |
| `restart — staged` | Saved to `settings.json` first, then merged into `.env` by `scripts/apply-settings.sh` on the host. Restart the stack to use it. |

## Why two steps for restart settings?

`docker compose` only reads the host `.env` at container-creation time, and
the dashboard container has neither a mount of the checkout root nor the
Docker socket. Giving it either would let the web UI rewrite host config
and recreate containers — exactly the privilege the update endpoint was
hardened to avoid. So the UI stages changes safely (schema-validated,
secrets never returned, atomic `0600` write) and a short host script does
the one privileged step, with a timestamped `.env` backup.

## API

- `GET /api/settings` — schema + effective values (secrets masked, `is_set` only).
- `PUT /api/settings` — validate + stage. Requires `ADMIN_TOKEN` when one is set.
- `GET /api/settings/export` — staged values as `.env` lines. Includes secrets,
  so it requires a configured `ADMIN_TOKEN` plus a valid Bearer token.

## First-run gotcha

The IoT container runs as `iotuser` and writes through the `./configs/iot`
bind mount. If `settings.json` cannot be created, check that the directory is
writable by that container user on the host.

## Agent install

See `docs/AGENT_INSTALL_PROMPT.md` for a copy-paste prompt and
`scripts/agent-install.sh` for the unattended installer it runs.
