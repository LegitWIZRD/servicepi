# ServicePi 1.0 release checklist

Tracking doc for the 1.0 production release. Each item has its own issue; fix
the issue, link it in the PR, and tick it off here. 1.0 is cut only when every
item below is closed (or explicitly accepted as a documented trade-off in the
release notes).

Review basis: `main` at `cafe807`, 2026-12-31. Local test suite: 59 passed.
CI Validate + Test Deployment pass; Security Scan fails (see #177).

## Blockers

- [ ] #177 Fix red CI: Security Scan SARIF upload fails on main
      (missing `security-events: write` permission; pin `trivy-action@master`)
- [ ] #178 Establish versioning and release process (tags, changelog, release workflow)
- [ ] #179 Pin container images instead of `:latest`
- [ ] #180 Stop publishing service ports directly on the host
      (Portainer `docker.sock` on HTTP `:9000` is host-root equivalent)

## Should fix before production

- [ ] #181 Run IoT API under a WSGI server instead of the Flask dev server
- [ ] #182 Add healthchecks to all services and gate startup on them
- [ ] #183 Bound backup growth and stop backing up `.env` indiscriminately
- [ ] #184 Make N8N HTTP/cookie settings env-driven instead of hardcoded
- [ ] #185 Enable branch protection on `main` and secret-scanning push protection

## Minor

- [ ] #186 Remove or implement the unused `ENABLE_WORDPRESS` flag

## Accepted trade-offs (document in release notes)

- Single-user LAN/Tailscale only: the dashboard has no authentication of its
  own, and all LAN services are plain HTTP unless Tailscale HTTPS certs are set up.
- `POST /api/system/update` authenticates but does not update the host — by
  design; real one-click updates need a host-side systemd helper.
- Open items #1, #2, #5, #8, #9 from
  `docs/SECURITY_REVIEW_2026-12-24.md` are tracked in the issues above.

## Release steps

1. All issues above closed (or accepted in the release notes).
2. Add a `1.0.0` entry to `CHANGELOG.md` (see #178).
3. Tag `v1.0.0` and publish a GitHub Release from the changelog entry.
