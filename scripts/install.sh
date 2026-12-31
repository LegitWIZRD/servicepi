#!/bin/bash

# ServicePi Installation Script
# Run this script on your Raspberry Pi to set up the initial installation

set -euo pipefail

# Configuration
REPO_URL="https://github.com/LegitWIZRD/servicepi.git"
INSTALL_DIR="${SERVICEPI_INSTALL_DIR:-/opt/servicepi}"
SERVICE_USER="servicepi"
ASSUME_YES=0
ENABLE_DNS=0
INSTALL_METRICS=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes) ASSUME_YES=1; shift ;;
    --enable-dns) ENABLE_DNS=1; shift ;;
    --metrics) INSTALL_METRICS=1; shift ;;
    --storage-folder) SERVICEPI_STORAGE_FOLDER="$2"; shift 2 ;;
    -*) echo "Unknown option: $1" >&2; exit 1 ;;
    *) INSTALL_DIR="$1"; shift ;;
  esac
done
if [ "${SERVICEPI_YES:-0}" = "1" ]; then ASSUME_YES=1; fi
if [ "${SERVICEPI_DNS:-0}" = "1" ]; then ENABLE_DNS=1; fi
if [ "${SERVICEPI_METRICS:-0}" = "1" ]; then INSTALL_METRICS=1; fi

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    error "This script must be run as root (use sudo)"
fi

log "Starting ServicePi installation..."

# Update system
log "Updating system packages..."
apt update && apt upgrade -y

# Install required packages
log "Installing required packages..."
apt install -y \
    docker.io \
    docker-compose-v2 \
    git \
    curl \
    wget \
    nano \
    htop \
    ufw \
    parted \
    e2fsprogs

# Clone repository first (needed for NVMe setup script)
log "Cloning ServicePi repository..."
if [ -d "$INSTALL_DIR" ]; then
    warning "Installation directory already exists, updating..."
    cd "$INSTALL_DIR"
    git pull
else
    git clone "$REPO_URL" "$INSTALL_DIR"
fi

# Provision .env BEFORE any docker compose invocation: docker-compose.yml
# requires five secrets (${VAR:?}) and fails if .env is missing/empty.
# ensure-env.sh is idempotent -- existing values are kept, only
# missing/empty/placeholder required values are generated, never printed.
log "Provisioning .env (required secrets are generated, not printed)..."
chmod +x "$INSTALL_DIR/scripts/ensure-env.sh"
"$INSTALL_DIR/scripts/ensure-env.sh" "$INSTALL_DIR"

# Set up NVMe storage for Docker (before starting Docker service)
log "Setting up NVMe storage for Docker containers..."
if [ -f "$INSTALL_DIR/scripts/setup-nvme-storage.sh" ]; then
    chmod +x "$INSTALL_DIR/scripts/setup-nvme-storage.sh"
    if [ -n "${SERVICEPI_STORAGE_FOLDER:-}" ]; then
        # Explicitly chosen folder: no prompt, same validation as --folder.
        "$INSTALL_DIR/scripts/setup-nvme-storage.sh" --folder "$SERVICEPI_STORAGE_FOLDER" --yes
    else
        if [ "$ASSUME_YES" = 1 ]; then
            "$INSTALL_DIR/scripts/setup-nvme-storage.sh" --yes
        else
            "$INSTALL_DIR/scripts/setup-nvme-storage.sh"
        fi
    fi
else
    warning "NVMe setup script not found, skipping NVMe storage setup"
fi

# Start and enable Docker
log "Starting Docker service..."
systemctl start docker
systemctl enable docker

# Create service user
if ! id "$SERVICE_USER" &>/dev/null; then
    log "Creating service user: $SERVICE_USER"
    useradd -r -s /bin/bash -d /home/$SERVICE_USER -m $SERVICE_USER
    usermod -aG docker $SERVICE_USER
else
    log "Service user $SERVICE_USER already exists"
fi

# Set permissions
log "Setting up permissions..."
chown -R $SERVICE_USER:$SERVICE_USER "$INSTALL_DIR"
chmod +x "$INSTALL_DIR/scripts/"*.sh

# Create systemd service for auto-updates (optional)
log "Creating systemd service for ServicePi..."
cat > /etc/systemd/system/servicepi-update.service << EOF
[Unit]
Description=ServicePi Update Service
After=network.target docker.service

[Service]
Type=oneshot
User=root
ExecStart=$INSTALL_DIR/scripts/update-pi.sh
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

# Create timer for periodic updates (optional)
cat > /etc/systemd/system/servicepi-update.timer << EOF
[Unit]
Description=ServicePi Update Timer
Requires=servicepi-update.service

[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
EOF

# Reload units now, but do NOT enable the daily update timer yet: if the
# first deploy below fails, an enabled timer would retry against a
# half-installed stack. Enable both only after a successful deploy.
systemctl daemon-reload

# Host metrics collector (opt-in: --metrics / SERVICEPI_METRICS=1)
if [ "$INSTALL_METRICS" = 1 ] && [ -f "$INSTALL_DIR/scripts/install-metrics.sh" ]; then
    chmod +x "$INSTALL_DIR/scripts/install-metrics.sh"
    "$INSTALL_DIR/scripts/install-metrics.sh" --yes "$INSTALL_DIR" || warning "Host metrics collector install failed; dashboard will show HTTP status only. Re-run: sudo $INSTALL_DIR/scripts/install-metrics.sh --yes"
else
    log "Skipping host metrics collector (opt-in: --metrics)"
fi

# Configure firewall
log "Configuring firewall..."
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow ssh
# ufw allow 53/tcp    # DNS for Pi-hole (uncomment if you enable DNS in docker-compose.yml)
# ufw allow 53/udp    # DNS for Pi-hole (uncomment if you enable DNS in docker-compose.yml)
ufw allow 80/tcp    # HTTP for web dashboard
ufw allow 443/tcp   # HTTPS for Tailscale (activated by scripts/setup-tailscale-certs.sh)
ufw allow 9000/tcp  # HTTP for Portainer
ufw allow 8080/tcp  # HTTP for IoT API
ufw allow 8053/tcp  # HTTP for Pi-hole Admin
ufw allow 5678/tcp  # HTTP for N8N
ufw allow 3000/tcp  # HTTP for OpenWebUI
ufw allow 8081/tcp  # HTTP for WordPress
ufw allow 8888/tcp  # HTTP for SearXNG
ufw --force enable

compose_files() {
    if [ -f "$INSTALL_DIR/docker-compose.pihole-dns.yml" ]; then
        echo "--env-file .env -f docker-compose.yml -f docker-compose.pihole-dns.yml"
    else
        echo "--env-file .env -f docker-compose.yml"
    fi
}

# Initial deployment
# Prefer docker compose (v2); fall back to the legacy binary.
if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD=(docker compose)
else
    COMPOSE_CMD=(docker-compose)
fi
log "Starting initial deployment..."
cd "$INSTALL_DIR"
# Validate interpolation first: a bad/missing required variable must fail
# here, before pull/up, not mid-deploy.
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
if ! "${COMPOSE_CMD[@]}" $(compose_files) config -q; then
    error "docker compose config validation failed. Check required values in $INSTALL_DIR/.env (see .env.example)."
fi
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
"${COMPOSE_CMD[@]}" $(compose_files) pull
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
"${COMPOSE_CMD[@]}" $(compose_files) up -d

# Wait for services to start
sleep 10

# Check status
log "Checking service status..."
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
"${COMPOSE_CMD[@]}" $(compose_files) ps

# First deploy succeeded -- now enable the daily update service/timer.
systemctl enable servicepi-update.service
systemctl enable servicepi-update.timer

if [ "$ENABLE_DNS" = 1 ]; then
    log "Enabling Pi-hole DNS..."
    "$INSTALL_DIR/scripts/enable-pihole-dns.sh" || warning "Pi-hole DNS not enabled; re-run: sudo $INSTALL_DIR/scripts/servicepi.sh enable-dns"
fi

TAILSCALE_AVAILABLE=false
if command -v tailscale &>/dev/null; then
    TAILSCALE_AVAILABLE=true
fi

success "ServicePi installation completed!"
echo ""
echo "🎉 Installation Summary:"
echo "  - Installation directory: $INSTALL_DIR"
echo "  - Service user: $SERVICE_USER"
echo "  - Auto-update service: enabled (daily)"
# Check if NVMe storage was configured
if [ -f "/etc/docker/daemon.json" ] && grep -q "data-root.*docker-storage" /etc/docker/daemon.json 2>/dev/null; then
    echo "  - Docker storage: NVMe drive configured"
else
    echo "  - Docker storage: Default location"
fi
echo "  - Web dashboard: http://$(hostname -I | awk '{print $1}') or http://servicepi.local"
echo "  - Portainer: http://$(hostname -I | awk '{print $1}'):9000 or http://portainer.local:9000"
echo "  - IoT API: http://$(hostname -I | awk '{print $1}'):8080 or http://iot.local:8080"
echo "  - Pi-hole Admin: http://$(hostname -I | awk '{print $1}'):8053/admin or http://pihole.local:8053/admin"
echo "  - N8N: http://$(hostname -I | awk '{print $1}'):5678 or http://n8n.local:5678"
echo "  - OpenWebUI: http://$(hostname -I | awk '{print $1}'):3000 or http://openwebui.local:3000"
echo "  - WordPress: http://$(hostname -I | awk '{print $1}'):8081 or http://wordpress.local:8081"
echo "  - SearXNG: http://$(hostname -I | awk '{print $1}'):8888 or http://searxng.local:8888"
echo ""
echo "📝 Next steps:"
echo "  1. Access the web dashboard to verify installation"
echo "  2. Configure Portainer (first-time setup)"
echo "  3. Configure Pi-hole admin (password generated into $INSTALL_DIR/.env -- check PIHOLE_PASSWORD there; never printed)"
echo "  4. Complete WordPress setup at http://$(hostname -I | awk '{print $1}'):8081"
echo "  5. Enable Pi-hole DNS: sudo $INSTALL_DIR/scripts/servicepi.sh enable-dns (publishes :53 via docker-compose.pihole-dns.yml)"
echo "  6. Generated secrets (Pi-hole password, ADMIN_TOKEN, WordPress DB passwords) are in $INSTALL_DIR/.env (mode 600) -- read them there, never from logs"
echo "  7. Set your device's DNS to $(hostname -I | awk '{print $1}') to use Pi-hole ad blocking"
echo "  8. Update configs/pihole/custom.list with your Pi's IP for .local domain resolution"
echo "  9. Customize services in docker-compose.yml as needed"
echo "  10. Automatic updates are already enabled (daily timer; manual update: sudo $INSTALL_DIR/scripts/update-pi.sh)"
if [ "$TAILSCALE_AVAILABLE" = true ]; then
    echo "  11. Optional: Set up Tailscale remote access: run 'sudo tailscale up' (if needed), then"
    echo "      run: sudo $INSTALL_DIR/scripts/setup-tailscale-certs.sh  (see docs/TAILSCALE_SETUP.md)"
else
    echo "  11. Optional: Install Tailscale later for remote access + HTTPS over tailnet"
    echo "      (ServicePi works normally without Tailscale)"
fi
echo ""
echo "🔧 Useful commands:"
echo "  - Manual update: sudo $INSTALL_DIR/scripts/servicepi.sh update"
echo "  - View logs: docker-compose -f $INSTALL_DIR/docker-compose.yml logs"
echo "  - Restart services: docker-compose -f $INSTALL_DIR/docker-compose.yml restart"
echo "  - NVMe setup: sudo $INSTALL_DIR/scripts/setup-nvme-storage.sh"
