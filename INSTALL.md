# ServicePi Installation Guide

This guide provides detailed, security-focused installation instructions for ServicePi on your Raspberry Pi 5.

## Table of Contents

- [Prerequisites](#prerequisites)
- [Security Considerations](#security-considerations)
- [Installation Methods](#installation-methods)
- [Post-Installation Setup](#post-installation-setup)
- [Verification](#verification)
- [Troubleshooting](#troubleshooting)

## Prerequisites

### Hardware Requirements

- **Raspberry Pi 5** (4GB or 8GB RAM recommended)
- **MicroSD card** (32GB or larger, Class 10 or better)
- **Network connection** (Ethernet recommended for initial setup)
- **Power supply** (Official Raspberry Pi 5 USB-C power supply recommended)
- **Optional**: NVMe SSD via PCIe HAT for improved storage performance

### Software Requirements

- **Raspberry Pi OS** (64-bit, Bookworm or later recommended)
- **Internet connection** for downloading packages and Docker images
- **SSH access** (if installing remotely)

### Knowledge Requirements

- Basic Linux command-line experience
- Understanding of Docker and containerization concepts
- Familiarity with text editors (nano, vim, etc.)

## Security Considerations

### Before You Begin

⚠️ **Important Security Notes:**

1. **Never run unverified scripts with root privileges** - Always inspect scripts before execution
2. **Default passwords must be changed** - Change all default credentials immediately after installation
3. **Network security** - Keep management interfaces behind a firewall or VPN
4. **Regular updates** - Keep your system and containers updated for security patches

### Network Security

ServicePi exposes several HTTP services on your local network:

- Port 80: Web dashboard
- Port 8080: IoT API
- Port 8053: Pi-hole Admin
- Port 9000: Portainer

**These services should ONLY be accessible on your trusted local network, not the internet.**

For remote access, use one of these methods:
- **VPN** (recommended): Set up WireGuard or Tailscale
- **SSH tunnel**: Forward ports through SSH
- **Reverse proxy with HTTPS**: Use Caddy or Nginx with Let's Encrypt

## Installation Methods

### Method 1: Secure Manual Installation (Recommended)

This is the recommended installation method as it allows you to inspect and verify the code before execution.

#### Step 1: Clone the Repository

```bash
# Create a temporary directory for verification
mkdir -p /tmp/servicepi-install
cd /tmp/servicepi-install

# Clone the repository
git clone https://github.com/LegitWIZRD/servicepi.git
cd servicepi
```

#### Step 2: Verify the Repository

```bash
# Check the latest commit
git log -1 --format="%H %s %an %ae"

# Optional: Verify the commit signature (if available)
git verify-commit HEAD

# Optional: Check the repository for any suspicious changes
git diff origin/main
```

#### Step 3: Inspect the Installation Script

**Always review scripts before running them with sudo!**

```bash
# View the installation script
less scripts/install.sh

# Or use your preferred editor
nano scripts/install.sh

# Check for any suspicious commands, especially:
# - Network requests (curl, wget)
# - File deletions (rm -rf)
# - User/permission changes
# - Service installations
```

#### Step 4: Run the Installation Script

Once you've verified the script is safe:

```bash
# Run the installation script
sudo ./scripts/servicepi.sh install
```

The installation script will:
1. Check for root privileges
2. Update system packages
3. Install Docker and Docker Compose
4. Create a dedicated `servicepi` user
5. Clone the repository to `/opt/servicepi`
6. Configure UFW firewall
7. Provision `.env` with generated secrets (via `scripts/ensure-env.sh`) and validate the compose file
8. Enable the daily update timer **only after** a successful first deploy
9. Display next steps

#### Step 5: Configure Environment Variables

There is no manual `cp .env.example .env` step. `scripts/install.sh` runs `scripts/ensure-env.sh` before deploying: it creates `/opt/servicepi/.env` from the template and generates random values for every compose-required secret (`PIHOLE_PASSWORD`, `WORDPRESS_DB_PASSWORD`, `WORDPRESS_DB_ROOT_PASSWORD`, `OPENWEBUI_SECRET_KEY`, `SEARXNG_SECRET_KEY`) plus `ADMIN_TOKEN` on fresh installs. The file is mode `0600`; secrets are never printed. Updates backfill only missing/empty values and never rotate live secrets.

```bash
# Read the generated values (Pi-hole password, ADMIN_TOKEN, WordPress DB passwords)
sudo grep -E '^(PIHOLE_PASSWORD|ADMIN_TOKEN|WORDPRESS_DB_.*PASSWORD)=' /opt/servicepi/.env

# Adjust non-secret settings (timezone, Pi IP, Ollama URL) if needed,
# then restart the affected services -- or use the Settings page
# at http://your-pi-ip/settings.html
sudo nano /opt/servicepi/.env
```

#### Step 6: Review and Customize Docker Compose

```bash
# Review the services configuration
sudo nano /opt/servicepi/docker-compose.yml

# Key things to check:
# - Port mappings (ensure they don't conflict with existing services)
# - Volume mounts (ensure paths exist)
# - Environment variables
# - Privileged containers (GPIO access is commented by default)
```

#### Step 7: Start the Services

```bash
# Navigate to the installation directory
cd /opt/servicepi

# Start all services
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml up -d

# Check service status
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml ps

# View logs
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs -f
```

### Method 2: Quick Installation (Less Secure)

⚠️ **WARNING**: This method downloads and executes a script from the internet with root privileges. Only use this if you trust the source and have a secure network connection.

**This method is NOT recommended for production use.**

```bash
# Download the script first
curl -o /tmp/servicepi-install.sh https://raw.githubusercontent.com/LegitWIZRD/servicepi/main/scripts/install.sh

# Inspect the script
less /tmp/servicepi-install.sh

# If you trust the script, run it
sudo bash /tmp/servicepi-install.sh
```

## Post-Installation Setup

### 1. Review the Generated Passwords

#### Pi-hole

The Pi-hole password was generated into `/opt/servicepi/.env` during install (see Step 5). To change it after installation:

```bash
# Change it on the Pi-hole container
docker exec -it servicepi-pihole pihole setpassword
```
#### Portainer

1. Access Portainer at `http://your-pi-ip:9000`
2. Create an admin account on first access
3. Use a strong password (12+ characters, mixed case, numbers, symbols)

### 2. Configure Firewall Rules

The installation script automatically configures UFW. Verify the rules:

```bash
# Check UFW status
sudo ufw status verbose

# Expected rules:
# - Port 22/tcp (SSH)
# - Port 80/tcp (HTTP)
# - Port 8080/tcp (IoT API)
# - Port 8053/tcp (Pi-hole Admin)
# - Port 9000/tcp (Portainer)
# - Port 53 (DNS, if enabled)
```

To restrict access to specific networks:

```bash
# Example: Allow Portainer only from local network
sudo ufw delete allow 9000/tcp
sudo ufw allow from 192.168.1.0/24 to any port 9000 proto tcp

# Reload firewall
sudo ufw reload
```

### 3. Enable Automatic Updates (Optional)

```bash
# Enable the systemd timer for daily updates
sudo systemctl enable --now servicepi-update.timer

# Check timer status
sudo systemctl status servicepi-update.timer

# View timer schedule
sudo systemctl list-timers servicepi-update.timer
```

### 4. Configure NVMe Storage (Optional)

If you have an NVMe SSD connected via PCIe HAT:

```bash
# Review the NVMe setup script
less /opt/servicepi/scripts/setup-nvme-storage.sh

# Run the setup script (this will format the drive!)
sudo /opt/servicepi/scripts/setup-nvme-storage.sh

# The script will:
# 1. Detect available NVMe drives (excluding boot drive)
# 2. Show drive information
# 3. Ask for confirmation (you must type "FORMAT")
# 4. Format the selected drive
# 5. Mount the drive to /opt/docker-storage
# 6. Configure Docker to use NVMe storage

# After setup, restart Docker
sudo systemctl restart docker

# Restart services
cd /opt/servicepi
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml down
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml up -d
```

### 5. Enable Pi-hole DNS (Optional)

By default, Pi-hole DNS (:53) is not published. Enable it with the tracked override:

```bash
sudo /opt/servicepi/scripts/enable-pihole-dns.sh

# Then configure your devices to use your Pi's IP as DNS server
# Example: Set DNS to 192.168.1.100 (your Pi's IP)
```

## Verification

### Check Service Health

```bash
# Check all containers are running
cd /opt/servicepi
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml ps

# Check web dashboard
curl http://localhost/health

# Check IoT API
curl http://localhost:8080/health

# Check Portainer
curl -I http://localhost:9000

# Check Pi-hole Admin
curl -I http://localhost:8053/admin
```

### Access Web Interfaces

From a computer on the same network:

- **Web Dashboard**: http://your-pi-ip/
- **Portainer**: http://your-pi-ip:9000/
- **IoT API**: http://your-pi-ip:8080/
- **Pi-hole Admin**: http://your-pi-ip:8053/admin

### View Logs

```bash
# All services
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs

# Specific service
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs web-backend
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs iot-service
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs portainer
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs pihole

# Follow logs in real-time
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml logs -f
```

## Troubleshooting

### Services Not Starting

```bash
# Check Docker daemon
sudo systemctl status docker

# Check Docker logs
sudo journalctl -u docker -n 50

# Restart Docker
sudo systemctl restart docker

# Recreate containers
cd /opt/servicepi
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml down
sudo docker compose --env-file /opt/servicepi/.env -f /opt/servicepi/docker-compose.yml up -d
```

### Port Conflicts

```bash
# Check which process is using a port
sudo netstat -tlnp | grep :80
sudo lsof -i :80

# Stop conflicting service (example: Apache)
sudo systemctl stop apache2
sudo systemctl disable apache2
```

### Permission Issues

```bash
# Fix ownership
sudo chown -R servicepi:servicepi /opt/servicepi

# Fix script permissions
sudo chmod +x /opt/servicepi/scripts/*.sh

# Fix Docker socket permissions
sudo usermod -aG docker servicepi
```

### Container Health Issues

```bash
# Check container logs
sudo docker logs servicepi-proxy
sudo docker logs servicepi-web-backend
sudo docker logs servicepi-iot
sudo docker logs servicepi-portainer
sudo docker logs servicepi-pihole

# Inspect container
sudo docker inspect servicepi-proxy

# Restart specific container
sudo docker restart servicepi-proxy
```

### Update Issues

```bash
# Check update log
sudo tail -f /var/log/servicepi-update.log

# Restore from backup
sudo ls -l /opt/servicepi-backups/

# Restore specific backup
sudo rm -rf /opt/servicepi
sudo cp -r /opt/servicepi-backups/servicepi-backup-YYYYMMDD-HHMMSS /opt/servicepi
