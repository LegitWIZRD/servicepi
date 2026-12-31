# ServicePi 🍓

A Raspberry Pi 5 Docker container management system with automated CI/CD deployment pipeline.

## Overview

ServicePi provides a complete infrastructure-as-code solution for running Docker containers on a Raspberry Pi 5. The repository contains all configuration files, deployment scripts, and CI/CD pipelines needed to automatically deploy and manage services on your Pi.

## Features

- 🐳 **Docker Compose** orchestration for multiple services
- 🔄 **Automated CI/CD** pipeline with GitHub Actions
- 🛡️ **Security scanning** with Trivy vulnerability scanner
- 📊 **Web dashboard** for monitoring services
- 🔧 **Container management** with Portainer
- 🚫 **Pi-hole DNS ad blocker** with curated blocklists
- 🔁 **N8N workflow automation** for integrations and automation
- 🤖 **OpenWebUI** for Large Language Model (LLM) interactions
- 🔍 **SearXNG** privacy-respecting metasearch engine with OpenWebUI integration
- 📝 **WordPress** (enabled by default) for user-friendly service directories
- 🌐 **Domain name resolution** with .local domain support
- 🚀 **One-command deployment** and updates
- 📝 **Configuration management** for all services
- 🔒 **Firewall configuration** and security hardening
- 🌐 **Reverse proxy** with domain-based routing
- 🔗 **Inter-service communication** capabilities
- 💾 **NVMe storage setup** for optimal container performance
- 📁 **Settings page** for changing timezone, DNS, URLs and passwords without editing files
- 📊 **Host metrics** (opt-in collector) for CPU/memory in the unified dashboard
- **Single entry point** (`scripts/servicepi.sh`) for install, update, and uninstall
- 📂 **Folder storage fallback** when no spare NVMe drive is available

## Quick Start

### 1. Initial Setup on Raspberry Pi

⚠️ **Security Note**: For detailed security-focused installation instructions, see [INSTALL.md](INSTALL.md).

**Recommended Installation Method (Secure):**

```bash
# Clone the repository to a temporary location
git clone https://github.com/LegitWIZRD/servicepi.git /tmp/servicepi-install
cd /tmp/servicepi-install

# IMPORTANT: Review the installation script before running it
less scripts/install.sh

# Once verified, run the installation script
sudo ./scripts/servicepi.sh install
```

**After Installation:**

The installer provisions `/opt/servicepi/.env` before deploying: `scripts/ensure-env.sh` copies `.env.example` and generates random values for every required secret (Pi-hole, WordPress DB, OpenWebUI, SearXNG, plus `ADMIN_TOKEN`). Secrets are never printed and the file is mode `0600`.

```bash
# Read the generated values (Pi-hole password, ADMIN_TOKEN, WordPress DB passwords)
sudo grep -E '^(PIHOLE_PASSWORD|ADMIN_TOKEN|WORDPRESS_DB_.*PASSWORD)=' /opt/servicepi/.env

# Optional: change a value by hand, then restart the affected service
sudo nano /opt/servicepi/.env
```

Unattended setup is the same command with flags: `SERVICEPI_TZ=America/Chicago sudo ./scripts/servicepi.sh install --yes` (see `docs/AGENT_INSTALL_PROMPT.md`).

For complete installation instructions with security best practices, see [INSTALL.md](INSTALL.md).

### 2. Access Your Services

After installation, access your services via HTTP using IP addresses or local domain names:

**Core Services:**
- **Web Dashboard**: `http://your-pi-ip/` or `http://servicepi.local/` (HTTP :80)
- **Portainer**: `http://your-pi-ip:9000/` or `http://portainer.local:9000/` (HTTP :9000)
- **IoT API**: `http://your-pi-ip:8080/` or `http://iot.local:8080/` (HTTP :8080)
- **Pi-hole Admin**: `http://your-pi-ip:8053/admin` or `http://pihole.local:8053/admin` (HTTP :8053)
- **N8N Workflow Automation**: `http://your-pi-ip:5678/` or `http://n8n.local:5678/` (HTTP :5678)
- **OpenWebUI**: `http://your-pi-ip:3000/` or `http://openwebui.local:3000/` (HTTP :3000)
- **SearXNG**: `http://your-pi-ip:8888/` or `http://searxng.local:8888/` (HTTP :8888)
- **WordPress**: `http://your-pi-ip:8081/` or `http://wordpress.local:8081/` (HTTP :8081)
- **Health Check**: `http://your-pi-ip/health`

⚠️ **Security Warning**: These services are HTTP-only and should ONLY be accessible on your trusted local network. Do NOT expose them directly to the internet. For remote access, use a VPN (WireGuard, Tailscale) or SSH tunnel.

**Pi-hole DNS**: To enable network-wide ad blocking, run `sudo scripts/enable-pihole-dns.sh` once (publishes :53 via the tracked `docker-compose.pihole-dns.yml` override, which `update-pi.sh` applies automatically), then point your devices at `your-pi-ip` as their DNS server.

**Local Domain Names**: To use `.local` domain names:
1. Edit `/opt/servicepi/configs/pihole/custom.list` and replace `<YOUR_PI_IP>` with your actual Pi IP address
2. Restart Pi-hole: `docker compose -f /opt/servicepi/docker-compose.yml -f /opt/servicepi/docker-compose.pihole-dns.yml restart pihole`
3. Configure your devices to use your Pi as their DNS server (see Pi-hole section below)

### 3. Configure Services

Edit the configuration files in `/opt/servicepi/configs/` to customize your services:

- `configs/nginx/proxy/default.conf` - Reverse-proxy routing (dashboard, API, all services)
- `configs/nginx/backend/default.conf` - Static dashboard server (internal)
- `configs/searxng/settings.yml` - SearXNG engine configuration
- `configs/web/settings.html` - Settings page (timezone, DNS, URLs, passwords)
- `configs/web/index.html` - Dashboard content
- `configs/iot/config.ini` - IoT service settings
- `configs/pihole/adlists.list` - Pi-hole blocklists
- `configs/pihole/custom.list` - Custom DNS entries

## Repository Structure

```
servicepi/
├── .github/workflows/    # CI/CD: validate, security scan, test deploy, weekly container check
├── configs/             # Service configuration files
│   ├── nginx/          # Reverse proxy (proxy/) and static backend (backend/)
│   ├── web/            # Unified dashboard, settings page, shared theme
│   ├── iot/            # IoT API (Flask), settings store, tests
│   ├── pihole/         # Pi-hole blocklists and custom DNS entries
│   └── searxng/        # SearXNG settings
├── scripts/            # Deployment and management scripts
│   ├── install.sh      # Interactive installation
│   ├── servicepi.sh     # Single entry point: install / update / uninstall
│   ├── update-pi.sh    # Update deployment script
│   ├── ensure-env.sh    # .env provisioning (shared by all installers)
│   ├── enable-pihole-dns.sh
│   ├── apply-settings.sh
│   ├── collect-metrics.py / install-metrics.sh
│   └── uninstall.sh
├── docs/               # SETTINGS.md, METRICS.md, TAILSCALE_SETUP.md, ...
├── docker-compose.yml  # Main service orchestration (images use :latest)
├── docker-compose.pihole-dns.yml  # Optional :53 override
├── .env.example        # Template for .env (secrets are generated, not shipped)
├── LICENSE             # MIT
└── README.md           # This file
```

## Services Included

### Core Services

#### Reverse Proxy (Nginx)
- Centralized routing for all services
- Domain name resolution support (.local domains)
- Security headers; CORS is handled by the IoT API (`CORS_ORIGINS` in `.env`), not by nginx
- CSRF token and cookie forwarding for Portainer
- WebSocket support for real-time updates

#### Web Dashboard

The unified dashboard (Overview / Stack / System / Events / Sensors tabs) shows live service health from `/api/services/status`, host and per-container CPU/memory from `/api/system/metrics`, and recent status changes.

- Service cards with launch links, CPU bars and sparklines
- Host system panel with CPU history chart
- **Settings page** (`/settings.html`): change timezone, Pi-hole DNS, URLs and passwords without editing files. Restart-type changes are staged and applied on the host by `scripts/apply-settings.sh` — see [docs/SETTINGS.md](docs/SETTINGS.md).
- **Host metrics collector** (opt-in): `scripts/collect-metrics.py` runs on the host and writes JSON the API serves read-only. Install with `SERVICEPI_METRICS=1 sudo scripts/install-metrics.sh --yes` (or `--metrics` on `servicepi.sh install`) — see [docs/METRICS.md](docs/METRICS.md). Without it, the dashboard shows HTTP status only.
#### Container Management (Portainer)
- Web-based Docker management interface
- Monitor container status and logs
- Manage Docker images and volumes
- WebSocket support for real-time updates

#### IoT API Service
- REST API for device management
- Sensor data collection and retrieval
- Inter-service communication capabilities
- GPIO access configuration for Pi hardware

#### Pi-hole DNS Ad Blocker
- Network-wide ad and tracker blocking
- DNS-level filtering for all devices
- Curated blocklists automatically applied
- Web-based admin interface for management
- Custom DNS entries support for .local domain resolution
- Query logging and statistics
- Blacklist/whitelist management

Access Pi-hole admin at `http://your-pi-ip:8053/admin` or `http://pihole.local:8053/admin`. To enable DNS blocking, run `sudo scripts/enable-pihole-dns.sh` once and configure your devices to use your Pi's IP address as their DNS server.

#### N8N Workflow Automation
- Powerful workflow automation and integration platform
- Visual workflow editor with 400+ integrations
- Connect and automate services (APIs, databases, IoT devices)
- Schedule workflows and trigger on events
- Self-hosted alternative to Zapier/Make
- WebSocket support for real-time updates

Access N8N at `http://your-pi-ip:5678/` or `http://n8n.local:5678/`. Create workflows to automate tasks between your ServicePi services and external platforms.

#### OpenWebUI
- Modern web interface for Large Language Models (LLMs)
- Connects to Ollama for local LLM inference
- Chat interface similar to ChatGPT
- Support for multiple models and conversations
- File upload and document analysis capabilities
- Markdown rendering and code syntax highlighting
- Configurable backend URL for flexible deployment

**Configuration:**

OpenWebUI connects to an Ollama instance to provide LLM capabilities. You can configure the Ollama server location in your `.env` file:

```bash
# For Ollama running on the Pi host (default)
OLLAMA_BASE_URL=http://host.docker.internal:11434

# For Ollama running on another machine on your network
OLLAMA_BASE_URL=http://192.168.1.100:11434

# For Ollama running in another Docker container
OLLAMA_BASE_URL=http://ollama:11434
```

Access OpenWebUI at `http://your-pi-ip:3000/` or `http://openwebui.local:3000/`. 

**Prerequisites:** OpenWebUI requires an Ollama instance to be running. Install Ollama on your Pi or another server before using OpenWebUI. Visit [https://ollama.ai](https://ollama.ai) for installation instructions.

#### SearXNG
- Privacy-respecting metasearch engine that aggregates results from multiple search engines
- No user tracking or data collection
- Supports dozens of search engines including Google, Bing, DuckDuckGo, Wikipedia, and more
- Integrates natively with OpenWebUI to provide web search for LLM conversations
- Configurable engine list and search preferences via `configs/searxng/settings.yml`

**Configuration:**

SearXNG is configured via `.env` variables and `configs/searxng/settings.yml`:

```bash
# Secret key for session encryption (generated into .env by ensure-env.sh;
# set a custom value only if you are managing .env by hand)
SEARXNG_SECRET_KEY=

# External base URL (optional - for proper link generation)
SEARXNG_BASE_URL=http://192.168.1.100:8888/

# Query URL used by OpenWebUI for web search integration
# Default points to the local SearXNG instance on the Docker network
SEARXNG_QUERY_URL=http://searxng:8080/search?q=<query>&format=json
```

**OpenWebUI Integration:**

SearXNG is pre-configured as the web search provider for OpenWebUI. To enable web search in OpenWebUI:
1. Open OpenWebUI at `http://your-pi-ip:3000/`
2. Go to **Admin Panel → Settings → Web Search**
3. Enable web search and verify the SearXNG URL is set to `http://searxng:8080/search?q=<query>&format=json`
   (or the value of `SEARXNG_QUERY_URL` in your `.env` file)

Access SearXNG directly at `http://your-pi-ip:8888/` or `http://searxng.local:8888/`.

### Optional Services

### WordPress
- User-friendly dashboard for creating service directories
- Content management system (CMS) for custom pages
- Easy-to-use interface for non-technical users
- MySQL database backend for content storage
- Extensive theme and plugin ecosystem

**WordPress is enabled by default** in ServicePi and ready to use at `http://your-pi-ip:8081/` or `http://wordpress.local:8081/`.

**Configuration:**

1. **Check the generated database passwords**: `install.sh` / `update-pi.sh` generate them into `/opt/servicepi/.env` (mode `0600`) via `scripts/ensure-env.sh`. Change them there if you want custom values, then restart the WordPress services.
2. **Complete WordPress setup:** Access at `http://your-pi-ip:8081/` and follow the installation wizard.

3. **Create your dashboard:** Use WordPress to build a custom landing page with service links and documentation.

**Use Case:** Create a simple landing page with links to all your ServicePi services, making it easy for family members or team members to find and access services.

## CI/CD Pipeline

The GitHub Actions workflow automatically:

1. **Validates** configuration files and scripts
2. **Scans** for security vulnerabilities
3. **Tests** deployment in a clean environment
4. **Notifies** when updates are ready for deployment

### Automatic Updates

`install.sh` enables the daily timer only after a successful first deploy. If it is not enabled, enable it manually:

```bash
sudo systemctl enable --now servicepi-update.timer
```

### Manual Updates

Update your Pi services manually:

```bash
sudo /opt/servicepi/scripts/servicepi.sh update
```

### Container Updates: `:latest` + Dependabot

All images in `docker-compose.yml` use `:latest`, so `sudo /opt/servicepi/scripts/servicepi.sh update` (or the daily timer) pulls the newest releases on each update. There is no pinned-version workflow to keep in sync.

**Dependabot** (`.github/dependabot.yml`) proposes weekly pull requests for Docker images, IoT Python dependencies, and GitHub Actions — review and merge those PRs. Review changes before merging; test on a dev Pi first if possible.

`container-version-check.yml` (weekly, Mondays 09:00 UTC) is a legacy pin-watcher: it only acts on images with an explicit pinned tag, so it currently finds nothing to do while images stay on `:latest`. Pin an individual image in `docker-compose.yml` if you want that workflow to manage it.

## Configuration

### Environment Variables

Do not hand-copy `.env.example` to `.env`: `scripts/ensure-env.sh` (run by `servicepi.sh install` / `update`) creates `.env` and generates random values for the five compose-required secrets — `PIHOLE_PASSWORD`, `WORDPRESS_DB_PASSWORD`, `WORDPRESS_DB_ROOT_PASSWORD`, `OPENWEBUI_SECRET_KEY`, `SEARXNG_SECRET_KEY` — plus `ADMIN_TOKEN` on fresh installs. Updates backfill only missing/empty values and never rotate live secrets. Edit `.env` directly for non-secret settings, or use the Settings page (`/settings.html`) for the common ones.

```bash
# Inspect the generated values (mode 0600; never printed by the scripts)
sudo grep -E '^(PIHOLE_PASSWORD|ADMIN_TOKEN)=' /opt/servicepi/.env

# Full template with every supported variable and defaults
sudo nano /opt/servicepi/.env.example
```

### NVMe Storage Setup

ServicePi automatically detects and configures NVMe drives for optimal container storage performance. During installation, the setup script will:

- **Automatically detect** additional NVMe drives (excluding boot drive)
- **Safely format** the selected drive after user confirmation
- **Mount** the drive to `/opt/docker-storage`
- **Configure Docker** to use NVMe storage for all containers and volumes

#### Manual NVMe Setup

To manually configure NVMe storage after installation:

```bash
# Run the NVMe setup script
sudo /opt/servicepi/scripts/setup-nvme-storage.sh

# View help and options
sudo /opt/servicepi/scripts/setup-nvme-storage.sh help
```

#### Safety Features

- **Boot drive protection**: Automatically excludes the OS/boot drive
- **User confirmation**: Requires explicit confirmation before formatting
- **Drive information**: Shows detailed drive information before proceeding
- **Graceful fallback**: Works without NVMe drives using default storage

#### Benefits

- **Performance**: NVMe storage provides faster I/O for containers
- **Separation**: Application storage separated from OS for security
- **Capacity**: Utilize full capacity of additional NVMe drives
- **Reliability**: Reduces wear on the primary OS drive

#### No spare NVMe drive? Use a folder instead

If the Pi has no spare NVMe drive, point Docker at a folder of your choice:

```bash
# Interactive: prompted when no spare NVMe is found
sudo /opt/servicepi/scripts/setup-nvme-storage.sh

# Explicit (no prompt):
sudo /opt/servicepi/scripts/setup-nvme-storage.sh --folder /mnt/data/servicepi --yes

# Or set it at install time:
SERVICEPI_STORAGE_FOLDER=/mnt/data/servicepi sudo /opt/servicepi/scripts/servicepi.sh install --yes
```

Docker then uses `<folder>/docker` as its data root. Nothing is formatted and no `/etc/fstab` entry is added, and there is **no fixed-size file**: data grows with app usage up to the capacity of the filesystem the folder lives on. Restart Docker afterwards (`systemctl restart docker`) if it was already running. The script refuses system directories and the ServicePi checkout, requires at least 2 GiB free, and warns if the folder shares the system root filesystem (Docker data can then fill the root). Full uninstall cleans the daemon config only — your folder is never unmounted or reformatted.

### Custom Services

Add your own services by editing `docker-compose.yml`:

```yaml
your-service:
  image: your-image:latest
  container_name: servicepi-your-service
  volumes:
    - ./configs/your-service:/app/config
  networks:
    - servicepi-network
```

### GPIO Access

⚠️ **Security Note**: GPIO access requires privileged container mode, which increases security risk.

For services that need GPIO access, uncomment the privileged mode in `docker-compose.yml`:

```yaml
privileged: true
devices:
  - /dev/gpiomem:/dev/gpiomem
```

**Only enable privileged mode if absolutely necessary for your use case.**

## Security

For comprehensive security information, see [SECURITY.md](SECURITY.md).

### Security Features

- **Firewall**: UFW configured to allow only necessary ports (SSH and HTTP services; DNS :53 is off by default and enabled via `scripts/enable-pihole-dns.sh`)
- **User isolation**: The checkout is owned by a dedicated `servicepi` user account (containers and `update-pi.sh` run as root)
- **Vulnerability scanning**: Automated security scans in CI/CD pipeline
- **Regular updates**: Automatic system and container updates
- **Network filtering**: Pi-hole provides DNS-level ad and malware blocking
- **Secret management**: `.env` is git-ignored, mode `0600`, and its required secrets are generated by `scripts/ensure-env.sh` rather than shipped as defaults
- **Container isolation**: Services communicate through internal Docker network
- **Minimal privileges**: Containers run with minimal required permissions

### Important Security Recommendations

⚠️ **Review the Generated Passwords**: After installation, immediately change:
- Pi-hole web interface password (generated into `/opt/servicepi/.env`; see the Quick Start)
- Portainer admin password (on first access)

⚠️ **Network Security**: 
- Keep management interfaces accessible only on your local network
- Use a VPN (WireGuard, Tailscale) for remote access
- Do NOT expose HTTP services directly to the internet
- Consider adding HTTPS via a reverse proxy for production use

⚠️ **Container Privileges**:
- Pi-hole requires `CAP_NET_ADMIN` for DNS functionality (necessary, cannot be removed)
- GPIO access (commented by default) requires `privileged: true` - only enable if needed
- Review any privileged containers before enabling

For detailed security guidelines, vulnerability reporting, and best practices, see [SECURITY.md](SECURITY.md).

## Monitoring

### Health Checks

- Web service: `http://your-pi-ip/health`
- Container status: `docker compose -f /opt/servicepi/docker-compose.yml ps`
- System logs: `journalctl -u servicepi-update`

### Logs

View service logs:

```bash
# All services
docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs

# Specific service
docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs web-backend
```

## Troubleshooting

### Common Issues

1. **Services not starting**: Check Docker daemon status
   ```bash
   sudo systemctl status docker
   ```

2. **Port conflicts**: Ensure ports 53 (only if DNS is enabled), 80, 443, 5678, 8053, 8080, 8081, 3000, 8888, and 9000 are available
   ```bash
   sudo ss -tlnp | grep -E ':(53|80|5678|8053|8080|8081|443|3000|8888|9000) '
   ```

3. **Permission issues**: Verify ownership
   ```bash
   sudo chown -R servicepi:servicepi /opt/servicepi
   ```

4. **Portainer CSRF validation errors**: The proxy is configured to forward all necessary headers. If you still experience issues:
   ```bash
   # Check nginx proxy logs
   docker logs servicepi-proxy
   
   # Verify nginx configuration
   docker exec servicepi-proxy nginx -t
   
   # Test proxy header forwarding
   /opt/servicepi/scripts/test-proxy-headers.sh
   ```

5. **Pi-hole DNS not working**: Check that Pi-hole is running and DNS ports are enabled
   ```bash
   # Check Pi-hole status
   docker logs servicepi-pihole
   
   # Enable DNS :53 once via the tracked override (see Pi-hole section above)
   sudo /opt/servicepi/scripts/enable-pihole-dns.sh
   # If ports are not enabled, edit docker-compose.pihole-dns.yml, not docker-compose.yml
   # (DNS :53 lives in docker-compose.pihole-dns.yml; never edit docker-compose.yml for it)
   sudo nano /opt/servicepi/docker-compose.pihole-dns.yml
   
   # Restart Pi-hole after enabling ports
   docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml -f /opt/servicepi/docker-compose.pihole-dns.yml up -d pihole
   
   # Test DNS resolution (only works if ports are enabled)
   dig @localhost example.com
   
   # Verify Pi-hole admin is accessible
   curl -I http://localhost:8053/admin
   
   # Update Pi-hole gravity (blocklists)
   docker exec servicepi-pihole pihole -g
   ```

6. **N8N Docker image tar header error**: If you encounter "failed to register layer: Error processing tar file(exit status 1): invalid tar header" during updates:
   ```bash
   # Clean Docker cache
   docker system prune -a -f
   
   # Pull n8n image specifically
   docker pull n8nio/n8n:latest
   
   # Run update script (now has automatic retry logic)
   sudo /opt/servicepi/scripts/servicepi.sh update
   
   # See full documentation
   cat /opt/servicepi/docs/N8N_TAR_HEADER_FIX.md
   ```

7. **N8N secure cookie error**: If you see "Your n8n server is configured to use a secure cookie" error, ensure the N8N_SECURE_COOKIE environment variable is properly configured:
   ```bash
   # Verify N8N configuration
   /opt/servicepi/scripts/test-n8n-config.sh
   
   # Check N8N logs
   docker logs servicepi-n8n
   
   # Restart N8N service
   docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml restart n8n
   
   # Access N8N via HTTP
   curl -I http://localhost:5678
   ```
   See [docs/N8N_SECURE_COOKIE_FIX.md](docs/N8N_SECURE_COOKIE_FIX.md) for more details.

8. **WordPress database connection errors**: Ensure the WordPress database is running and credentials match
   ```bash
   # Check WordPress and database status
   docker logs servicepi-wordpress
   docker logs servicepi-wordpress-db
   
   # Verify database connection
   docker exec servicepi-wordpress-db mysql -u wordpress -p -e "SHOW DATABASES;"
   
   # Restart WordPress services
   docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml restart wordpress wordpress-db
   
   # Access WordPress setup
   curl -I http://localhost:8081
   ```

9. **Local domain names not resolving**: Ensure Pi-hole custom.list is configured and DNS is set
    ```bash
    # Edit Pi-hole custom DNS entries
    sudo nano /opt/servicepi/configs/pihole/custom.list
    # Replace <YOUR_PI_IP> with your actual Pi IP address
    
    # Restart Pi-hole to apply changes
    docker compose -f /opt/servicepi/docker-compose.yml -f /opt/servicepi/docker-compose.pihole-dns.yml restart pihole
    
    # Verify DNS resolution (requires Pi-hole DNS enabled)
    dig @localhost servicepi.local
    dig @localhost wordpress.local
    
    # Check your device's DNS settings - should point to Pi IP
    # Alternatively, edit /etc/hosts on your device:
    # <PI_IP> servicepi.local wordpress.local
    ```

### Backup and Recovery

Create backup:
```bash
sudo /opt/servicepi/scripts/servicepi.sh update --backup-only
```

Restore from backup (the trailing `/.` includes dotfiles such as `.env`):
```bash
sudo cp -a /opt/servicepi-backups/servicepi-backup-YYYYMMDD-HHMMSS/. /opt/servicepi/
```

## Contributing

Contributions are welcome! Please follow these guidelines:

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/your-feature`)
3. Make your changes following the coding standards
4. Test thoroughly (run shellcheck, validate `docker compose config` and run `python -m pytest configs/iot/tests scripts/tests`)
5. Commit your changes with descriptive messages
6. Submit a pull request

### Development Tools

- **Pre-commit hooks**: See `.pre-commit-config.yaml.example` for code quality checks
- **Dependabot**: `.github/dependabot.yml` is active (weekly: Docker, pip, GitHub Actions)
- **Shellcheck**: Validate shell scripts before committing
- **Docker Compose validation**: Run `docker compose config` to validate syntax

For more information, see:
- [Security Policy](SECURITY.md) - Vulnerability reporting and security guidelines
- [Installation Guide](INSTALL.md) - Detailed installation instructions
- [Dependency Management](docs/DEPENDENCY_MANAGEMENT.md) - How to update dependencies
- [Optional Services Guide](docs/OPTIONAL_SERVICES.md) - WordPress setup
- [Domain Name Resolution](docs/DOMAIN_NAME_RESOLUTION.md) - Configure .local domains

## Additional Documentation

- **[SECURITY.md](SECURITY.md)** - Security policy, vulnerability reporting, and best practices
- **[INSTALL.md](INSTALL.md)** - Detailed installation guide with security focus
- **[docs/DEPENDENCY_MANAGEMENT.md](docs/DEPENDENCY_MANAGEMENT.md)** - Managing and updating dependencies
- **[docs/PIHOLE_INTEGRATION.md](docs/PIHOLE_INTEGRATION.md)** - Pi-hole setup and configuration
- **[docs/CSRF_PROXY_FIX.md](docs/CSRF_PROXY_FIX.md)** - Portainer CSRF configuration
- **[docs/N8N_SECURE_COOKIE_FIX.md](docs/N8N_SECURE_COOKIE_FIX.md)** - N8N HTTP-only configuration
- **[docs/OPTIONAL_SERVICES.md](docs/OPTIONAL_SERVICES.md)** - WordPress setup guide
- **[docs/DOMAIN_NAME_RESOLUTION.md](docs/DOMAIN_NAME_RESOLUTION.md)** - Configure .local domain names
- **[docs/SETTINGS.md](docs/SETTINGS.md)** - Settings page and host-side apply-settings flow
- **[docs/METRICS.md](docs/METRICS.md)** - Host metrics collector (opt-in)
- **[docs/TAILSCALE_SETUP.md](docs/TAILSCALE_SETUP.md)** - Remote access and HTTPS over Tailscale
- **[docs/AGENT_INSTALL_PROMPT.md](docs/AGENT_INSTALL_PROMPT.md)** - Prompt for an AI agent to install ServicePi unattended

## License

This project is released under the [MIT License](LICENSE).

## Support

For issues and questions:
- Create an issue in this repository
- Check existing issues for solutions
- Review logs for error details
