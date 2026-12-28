#!/bin/bash

# ServicePi Update Script
# This script pulls the latest configurations and updates Docker containers

set -euo pipefail

# Configuration
REPO_URL="https://github.com/LegitWIZRD/servicepi.git"
INSTALL_DIR="/opt/servicepi"
LOG_FILE="/var/log/servicepi-update.log"
BACKUP_DIR="/opt/servicepi-backups"

# Prefer `docker compose` (v2); fall back to the legacy binary.
if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD=(docker compose)
else
    COMPOSE_CMD=(docker-compose)
fi

# Base compose file plus the Pi-hole DNS override when enabled. The
# override is tracked, so it survives updates; never hand-edit ports in
# docker-compose.yml instead (see scripts/enable-pihole-dns.sh).
compose_files() {
    if [ -f "$INSTALL_DIR/docker-compose.pihole-dns.yml" ]; then
        echo "--env-file .env -f docker-compose.yml -f docker-compose.pihole-dns.yml"
    else
        echo "--env-file .env -f docker-compose.yml"
    fi
}

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Logging function
log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $1" | tee -a "$LOG_FILE"
}

# Error handling
error_exit() {
    echo -e "${RED}ERROR: $1${NC}" | tee -a "$LOG_FILE"
    exit 1
}

# Success message
success() {
    echo -e "${GREEN}SUCCESS: $1${NC}" | tee -a "$LOG_FILE"
}

# Warning message
warning() {
    echo -e "${YELLOW}WARNING: $1${NC}" | tee -a "$LOG_FILE"
}

# Check if running as root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root (use sudo)"
    fi
}

# Create backup of current configuration
create_backup() {
    log "Creating backup of current configuration..."
    
    if [ -d "$INSTALL_DIR" ]; then
        BACKUP_NAME="servicepi-backup-$(date '+%Y%m%d-%H%M%S')"
        mkdir -p "$BACKUP_DIR"
        cp -r "$INSTALL_DIR" "$BACKUP_DIR/$BACKUP_NAME"
        success "Backup created at $BACKUP_DIR/$BACKUP_NAME"
    else
        warning "No existing installation found to backup"
    fi
}

# Pull latest repository changes
update_repo() {
    log "Updating repository..."
    
    if [ -d "$INSTALL_DIR/.git" ]; then
        cd "$INSTALL_DIR"
        git fetch origin
        # Preserve local edits (e.g. compose tweaks) instead of destroying
        # them with reset --hard, which is what used to silently reset
        # Pi-hole ports on every update.
        local stash_ref_before stash_ref_after stashed=0
        stash_ref_before="$(git rev-parse --verify -q refs/stash || true)"
        git stash push -m "servicepi-update-$(date +%Y%m%d-%H%M%S)" --include-untracked || true
        stash_ref_after="$(git rev-parse --verify -q refs/stash || true)"
        if [ "$stash_ref_before" != "$stash_ref_after" ]; then stashed=1; fi
        if ! git pull --ff-only origin main; then
            # .env (untracked) is in the stash: restore it before bailing,
            # otherwise a failed pull silently takes .env with it.
            if [ "$stashed" = "1" ]; then
                warning "git pull failed; restoring stashed local changes (.env included)..."
                git stash pop || warning "Stash pop conflicted; local changes are preserved in git stash list."
            fi
            error_exit "git pull --ff-only failed; local history diverged. Resolve manually, then re-run."
        fi
        if [ "$stashed" = "1" ] && ! git stash pop; then
            warning "Stash pop conflicted; local changes are preserved in git stash list. Upstream version is live."
        fi
        success "Repository updated successfully"
    else
        log "Cloning repository for first time..."
        mkdir -p "$(dirname "$INSTALL_DIR")"
        git clone "$REPO_URL" "$INSTALL_DIR"
        success "Repository cloned successfully"
    fi
}

# Provision/backfill .env BEFORE any compose invocation: fresh clones
# have no .env at all, and existing ones may carry empty/placeholder
# required values. Idempotent -- non-empty secrets are never rotated.
ensure_env() {
    if [ ! -f scripts/ensure-env.sh ]; then
        error_exit "scripts/ensure-env.sh not found after git pull; containers left untouched."
    fi
    chmod +x scripts/ensure-env.sh
    scripts/ensure-env.sh "$INSTALL_DIR" || error_exit ".env provisioning/validation failed; containers left untouched."
}

# Update Docker containers
update_containers() {
    log "Updating Docker containers..."
    
    cd "$INSTALL_DIR"
    ensure_env
    # Validate interpolation before pull/down: a missing required variable
    # must abort here, never after down has stopped the running stack.
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
    if ! "${COMPOSE_CMD[@]}" $(compose_files) config -q; then
        error_exit "docker compose config validation failed; containers left untouched. Check required values in $INSTALL_DIR/.env."
    fi
    
    # Clean up any corrupted or dangling images first
    log "Cleaning up Docker cache to prevent corrupted layer issues..."
    docker builder prune -f || true
    
    # Pull latest images with retry logic
    log "Pulling latest Docker images..."
    local max_retries=3
    local retry_count=0
    local pull_success=false
    
    while [ $retry_count -lt $max_retries ]; do
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
        if "${COMPOSE_CMD[@]}" $(compose_files) pull; then
            pull_success=true
            break
        else
            retry_count=$((retry_count + 1))
            if [ $retry_count -lt $max_retries ]; then
                warning "Docker pull failed (attempt $retry_count/$max_retries), retrying..."
                sleep 5
            else
                error_exit "Failed to pull Docker images after $max_retries attempts. Please check your internet connection and Docker setup."
            fi
        fi
    done
    
    if [ "$pull_success" = true ]; then
        success "Docker images pulled successfully"
    fi
    
    # Stop and recreate containers with new configurations
    log "Stopping existing containers..."
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
    "${COMPOSE_CMD[@]}" $(compose_files) down
    
    log "Starting updated containers..."
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
    "${COMPOSE_CMD[@]}" $(compose_files) up -d
    
    # Clean up old images
    log "Cleaning up unused Docker images..."
    docker image prune -f --filter dangling=true
    
    success "Docker containers updated successfully"
}

# Check container health
check_health() {
    log "Checking container health..."
    
    cd "$INSTALL_DIR"
    
    # Poll the dashboard health endpoint instead of grepping ps output
    # (format differs between docker-compose v1 and v2).
    for _ in $(seq 1 30); do
        if curl -fs -o /dev/null http://localhost/health; then
            success "Dashboard health check passed"
            return 0
        fi
        sleep 2
    done
    warning "Dashboard did not become healthy within 60s"
    # shellcheck disable=SC2046 # compose_files() output is flags, intentionally split
    "${COMPOSE_CMD[@]}" $(compose_files) ps
}

refresh_metrics_collector() {
    # Opt-in only: install if explicitly requested, refresh if already
    # enabled (the collector script itself is updated by the git pull).
    if [ "${SERVICEPI_METRICS:-}" = "1" ]; then
        log "Installing/updating host metrics collector (SERVICEPI_METRICS=1)..."
        chmod +x scripts/install-metrics.sh 2>/dev/null || true
        if ! scripts/install-metrics.sh --yes "$INSTALL_DIR"; then
            log "Metrics collector install failed; continuing with status-only dashboard."
        fi
    elif systemctl is-enabled --quiet servicepi-metrics.timer 2>/dev/null; then
        log "Metrics collector already installed; refreshing once..."
        timeout 20 python3 scripts/collect-metrics.py --output configs/iot/system_metrics.json || log "Metrics refresh failed; timer will retry."
    else
        log "Host metrics collector not installed (opt-in); skipping."
    fi
}

# Main update process
main() {
    log "Starting ServicePi update process..."
    
    check_root
    create_backup
    update_repo
    update_containers
    refresh_metrics_collector
    check_health
    
    success "ServicePi update completed successfully!"
    log "Update process finished"
}

# Handle script arguments
case "${1:-}" in
    --dry-run)
        log "DRY RUN: Would update ServicePi installation"
        echo "This would:"
        echo "1. Create backup of current configuration"
        echo "2. Pull latest repository changes"
        echo "3. Update Docker containers"
        echo "4. Check container health"
        ;;
    --backup-only)
        log "Creating backup only..."
        check_root
        create_backup
        ;;
    --help|-h)
        echo "ServicePi Update Script"
        echo ""
        echo "Usage: $0 [options]"
        echo ""
        echo "Options:"
        echo "  --dry-run       Show what would be done without making changes"
        echo "  --backup-only   Create backup without updating"
        echo "  --help, -h      Show this help message"
        echo ""
        echo "Default: Run full update process"
        ;;
    *)
        main
        ;;
esac
