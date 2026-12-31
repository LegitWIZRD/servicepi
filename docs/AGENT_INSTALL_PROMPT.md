# Install ServicePi with an AI agent

Give the whole block below to any coding agent (Claude Code, Codex, Open WebUI
agent, etc.) running on the target Raspberry Pi. It asks only the choices that
change the install, uses safe defaults otherwise, and never asks you to paste
secrets into chat.

---

```text
Install ServicePi on this Raspberry Pi (Debian/Ubuntu) from
https://github.com/LegitWIZRD/servicepi and configure it to my liking.

Rules:
- Ask me ONLY: timezone (default America/New_York), Pi IP (default: detect it),
  whether Ollama runs on this Pi (default: yes, http://host.docker.internal:11434),
  and install directory (default /opt/servicepi). Accept my answers or defaults.
- Generate ALL passwords and secret keys yourself with openssl/secrets (never use
  the CHANGEME defaults, never print or ask me to paste a secret).
- Clone the repo, run scripts/servicepi.sh install --yes (sudo), then verify: docker compose
  ps shows the stack, and http://127.0.0.1/health returns healthy.
- Do NOT edit docker-compose.yml by hand for routine settings. After install,
  open the Settings page at http://<pi-ip>/settings.html and apply any remaining
  preferences I give you there (timezone, Pi-hole DNS, n8n / OpenWebUI URLs,
  passwords). If I change restart-staged settings, run
  sudo ./scripts/apply-settings.sh --restart from the install directory.
- If a step fails, stop, show the relevant docker compose logs, and tell me the
  smallest fix. Do not delete volumes or reset data without asking me first.
- Finish with the dashboard, Settings, Portainer, Pi-hole, n8n, OpenWebUI and
  WordPress URLs.
```

---

## Without an agent

```bash
# On the Pi (needs sudo, git, curl):
git clone https://github.com/LegitWIZRD/servicepi.git /opt/servicepi
sudo /opt/servicepi/scripts/servicepi.sh install --yes
```

Then open `http://<pi-ip>/settings.html`. Full manual setup is in `INSTALL.md`.
