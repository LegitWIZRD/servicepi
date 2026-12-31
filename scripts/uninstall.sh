#!/bin/bash

# ServicePi Uninstall Script
# Provides partial removal with data intact or full removal with storage cleanup

set -e

# Configuration
INSTALL_DIR="/opt/servicepi"
SERVICE_USER="servicepi"
UPDATE_SERVICE="/etc/systemd/system/servicepi-update.service"
UPDATE_TIMER="/etc/systemd/system/servicepi-update.timer"
NVME_MOUNT_POINT="/opt/docker-storage"
DOCKER_DAEMON_CONFIG="/etc/docker/daemon.json"
FULL_UNINSTALL_STORAGE_DEVICE=""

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

check_root() {
    if [ "$EUID" -ne 0 ]; then
        error "This script must be run as root (use sudo)"
    fi
}

confirm() {
    local prompt="$1"
    local response

    read -r -p "$prompt (yes/no): " response
    [ "$response" = "yes" ]
}

compose_cmd() {
    if docker compose version >/dev/null 2>&1; then
        docker compose "$@"
    elif command -v docker-compose >/dev/null 2>&1; then
        docker-compose "$@"
    else
        error "Docker Compose is not installed"
    fi
}

stop_containers() {
    local remove_volumes="${1:-false}"

    if [ -d "$INSTALL_DIR" ]; then
        log "Stopping ServicePi containers..."
        cd "$INSTALL_DIR"
        if [ "$remove_volumes" = true ]; then
            if compose_cmd down -v --remove-orphans; then
                success "ServicePi containers and volumes removed"
            else
                warning "Docker Compose shutdown reported an issue, continuing cleanup"
            fi
        else
            if compose_cmd down --remove-orphans; then
                success "ServicePi containers stopped"
            else
                warning "Docker Compose shutdown reported an issue, continuing cleanup"
            fi
        fi
    else
        warning "Installation directory not found, skipping Docker Compose shutdown"
    fi
}

remove_containers_by_name() {
    local containers

    containers="$(docker ps -aq --filter 'name=^servicepi-' || true)"
    if [ -n "$containers" ]; then
        log "Removing remaining ServicePi containers..."
        while IFS= read -r container; do
            if [ -n "$container" ]; then
                docker rm -f "$container" >/dev/null 2>&1 || true
            fi
        done <<EOF
$containers
EOF
        success "Remaining ServicePi containers removed"
    fi
}

remove_metrics_collector() {
    log "Removing ServicePi host metrics collector..."
    systemctl disable --now servicepi-metrics.timer >/dev/null 2>&1 || true
    systemctl disable --now servicepi-metrics.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/servicepi-metrics.service /etc/systemd/system/servicepi-metrics.timer
    systemctl daemon-reload
    success "Host metrics collector removed"
}

remove_update_services() {
    log "Removing ServicePi update service..."
    systemctl disable --now servicepi-update.timer >/dev/null 2>&1 || true
    systemctl disable --now servicepi-update.service >/dev/null 2>&1 || true
    rm -f "$UPDATE_SERVICE" "$UPDATE_TIMER"
    systemctl daemon-reload
    success "ServicePi update service removed"
}

remove_service_user() {
    if id "$SERVICE_USER" >/dev/null 2>&1; then
        log "Removing service user: $SERVICE_USER"
        if ! userdel -r "$SERVICE_USER" >/dev/null 2>&1; then
            warning "Could not remove the home directory with userdel -r; removing the account only"
            if ! userdel "$SERVICE_USER"; then
                error "Failed to remove service user: $SERVICE_USER"
            fi
        fi
        success "Service user removed"
    fi
}

remove_installation() {
    if [ -d "$INSTALL_DIR" ]; then
        log "Removing installation directory: $INSTALL_DIR"
        rm -rf "$INSTALL_DIR"
        success "Installation directory removed"
    fi
}

resolve_storage_device() {
    local source_device fstab_line fstab_spec

    source_device="$(findmnt -n -o SOURCE "$NVME_MOUNT_POINT" 2>/dev/null || true)"
    if [ -n "$source_device" ]; then
        echo "$source_device"
        return 0
    fi

    fstab_line="$(grep -E "[[:space:]]${NVME_MOUNT_POINT}[[:space:]]" /etc/fstab 2>/dev/null | tail -n1 || true)"
    if [ -z "$fstab_line" ]; then
        return 0
    fi

    fstab_spec="$(echo "$fstab_line" | awk '{print $1}')"
    case "$fstab_spec" in
        UUID=*)
            blkid -U "${fstab_spec#UUID=}" 2>/dev/null || true
            ;;
        LABEL=*)
            blkid -L "${fstab_spec#LABEL=}" 2>/dev/null || true
            ;;
        /dev/*)
            echo "$fstab_spec"
            ;;
    esac
}

assert_safe_storage_device() {
    local storage_device="$1" root_source root_disk storage_disk root_physical_disk storage_physical_disk

    root_source="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
    root_disk="$(lsblk -no PKNAME "$root_source" 2>/dev/null || true)"
    storage_disk="$(lsblk -no PKNAME "$storage_device" 2>/dev/null || true)"
    root_physical_disk="$root_disk"
    storage_physical_disk="$storage_disk"

    if [ -z "$root_physical_disk" ] && [ -n "$root_source" ]; then
        root_physical_disk="$(basename "$root_source")"
    fi

    if [ -z "$storage_physical_disk" ] && [ -n "$storage_device" ]; then
        storage_physical_disk="$(basename "$storage_device")"
    fi

    if [ -n "$storage_device" ] && [ -n "$root_source" ] && [ "$storage_device" = "$root_source" ]; then
        error "Refusing to reformat the root filesystem"
    fi

    if [ -z "$root_physical_disk" ] || [ -z "$storage_physical_disk" ]; then
        error "Unable to safely identify the storage device for reformatting"
    fi

    if [ "$root_physical_disk" = "$storage_physical_disk" ]; then
        error "Refusing to reformat storage on the same physical disk as the root filesystem"
    fi

    echo "$storage_device"
}

# Folder storage (--folder) sets data-root to a user-chosen directory.
# It must never be unmounted or reformatted on uninstall.
configured_data_root() {
    if command -v python3 >/dev/null 2>&1 && [ -f "$DOCKER_DAEMON_CONFIG" ]; then
        python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('data-root', ''))" "$DOCKER_DAEMON_CONFIG" 2>/dev/null || true
        return 0
    fi
    if [ -f "$DOCKER_DAEMON_CONFIG" ]; then
        grep -o '"data-root"[^,]*' "$DOCKER_DAEMON_CONFIG" 2>/dev/null | cut -d'"' -f4 || true
    fi
}

is_folder_storage() {
    local data_root
    data_root="$(configured_data_root)"
    [ -n "$data_root" ] && [ "$data_root" != "$NVME_MOUNT_POINT/docker" ]
}

validate_storage_target() {
    if is_folder_storage; then
        warning "Docker data-root is a user folder (not an NVMe mount); full uninstall will not unmount or reformat it"
        return 0
    fi
    local storage_device

    storage_device="$(resolve_storage_device)"
    if [ -z "$storage_device" ]; then
        warning "No configured storage device could be identified for reformatting"
        return 0
    fi

    FULL_UNINSTALL_STORAGE_DEVICE="$(assert_safe_storage_device "$storage_device")"
}

cleanup_storage_config() {
    if is_folder_storage; then
        log "Folder storage detected; removing ServicePi Docker daemon config only (folder left untouched)"
        if [ -f "$DOCKER_DAEMON_CONFIG" ]; then
            if command -v python3 >/dev/null 2>&1; then
                python3 - "$DOCKER_DAEMON_CONFIG" <<'PY'
import json, os, sys, tempfile
path = sys.argv[1]
with open(path, encoding="utf-8") as handle: data = json.load(handle)
for key in ("data-root", "storage-driver", "log-driver", "log-opts"): data.pop(key, None)
if data:
    fd, tmp_path = tempfile.mkstemp(dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=4, sort_keys=True); handle.write(chr(10))
    finally:
        os.replace(tmp_path, path)
else:
    os.remove(path)
PY
            else
                rm -f "$DOCKER_DAEMON_CONFIG"
            fi
        fi
        return 0
    fi
    local storage_device

    storage_device="$FULL_UNINSTALL_STORAGE_DEVICE"
    if [ -z "$storage_device" ]; then
        warning "No validated storage device is available for reformatting"
        return 0
    fi

    log "Unmounting configured storage: $NVME_MOUNT_POINT"
    umount "$NVME_MOUNT_POINT" >/dev/null 2>&1 || true

    if grep -q "$NVME_MOUNT_POINT" /etc/fstab 2>/dev/null; then
        log "Removing $NVME_MOUNT_POINT from /etc/fstab"
        sed -i "\\|$NVME_MOUNT_POINT|d" /etc/fstab
    fi

    if [ -f "$DOCKER_DAEMON_CONFIG" ] && grep -q "$NVME_MOUNT_POINT/docker" "$DOCKER_DAEMON_CONFIG" 2>/dev/null; then
        log "Removing ServicePi Docker daemon configuration"
        if command -v python3 >/dev/null 2>&1; then
            if ! python3 - "$DOCKER_DAEMON_CONFIG" <<'PY'
import json
import os
import sys
import tempfile

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)

for key in ("data-root", "storage-driver", "log-driver", "log-opts"):
    data.pop(key, None)

if data:
    fd, tmp_path = tempfile.mkstemp(dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=4, sort_keys=True)
            handle.write("\n")
        os.replace(tmp_path, path)
else:
    os.remove(path)
PY
            then
                warning "Could not safely edit the Docker daemon config; removing it entirely"
                rm -f "$DOCKER_DAEMON_CONFIG"
            fi
        else
            warning "python3 is not available; removing the Docker daemon config file entirely"
            rm -f "$DOCKER_DAEMON_CONFIG"
        fi
    fi

    if [ -n "$storage_device" ]; then
        warning "Reformatting configured storage device: $storage_device"
        if ! wipefs -a "$storage_device"; then
            error "Failed to wipe filesystem signatures from $storage_device"
        fi
        if ! mkfs.ext4 -F "$storage_device"; then
            error "Failed to format $storage_device with ext4"
        fi
        if ! e2label "$storage_device" "docker-storage"; then
            error "Failed to label $storage_device"
        fi
        success "Configured storage device reformatted"
    else
        warning "No configured storage device could be identified for reformatting"
    fi
}

partial_uninstall() {
    log "Performing partial uninstall (data will be preserved)..."
    stop_containers false
    remove_metrics_collector
    remove_update_services
    success "Partial uninstall complete"
    echo "ServicePi data and installation files were left intact in $INSTALL_DIR"
}

full_uninstall() {
    log "Performing full uninstall..."
    validate_storage_target
    if [ -n "$FULL_UNINSTALL_STORAGE_DEVICE" ]; then
        warning "Full uninstall will permanently erase and reformat: $FULL_UNINSTALL_STORAGE_DEVICE"
        read -r -p "Type ERASE to continue: " erase_confirm
        if [ "$erase_confirm" != "ERASE" ]; then
            log "Full uninstall cancelled before storage wipe"
            exit 0
        fi
    fi
    if ! confirm "Continue with full uninstall"; then
        log "Full uninstall cancelled"
        exit 0
    fi
    stop_containers true
    remove_containers_by_name
    remove_metrics_collector
    remove_update_services
    remove_installation
    remove_service_user
    cleanup_storage_config
    success "Full uninstall complete"
}

print_help() {
    cat <<'EOF'
ServicePi Uninstall Script

Usage: sudo ./scripts/uninstall.sh [partial|full|--partial|--full|--dry-run]

Options:
  partial, --partial   Remove containers and update services, preserving data
  full, --full         Remove ServicePi, delete data, and reformat configured storage
  --dry-run            Show what would happen without making changes (no root required)
  -h, --help           Show this help message

If no mode is provided, the script will prompt interactively.
EOF
}

main() {
    local mode=""
    local dry_run=false

    for arg in "$@"; do
        case "$arg" in
            partial|--partial)
                if [ -n "$mode" ] && [ "$mode" != "partial" ]; then
                    error "Cannot combine partial and full uninstall modes"
                fi
                mode="partial"
                ;;
            full|--full)
                if [ -n "$mode" ] && [ "$mode" != "full" ]; then
                    error "Cannot combine partial and full uninstall modes"
                fi
                mode="full"
                ;;
            --dry-run)
                dry_run=true
                ;;
            -h|--help|help)
                print_help
                exit 0
                ;;
            *)
                error "Unknown option: $arg"
                ;;
        esac
    done

    if [ "$dry_run" = false ]; then
        check_root
    fi

    if [ "$dry_run" = true ] && [ -z "$mode" ]; then
        log "DRY RUN mode selected"
        echo "Specify --partial or --full to preview a specific uninstall path."
        echo "Partial: stop containers and remove update services while preserving data."
        echo "Full: stop containers and volumes, remove data, remove update services, reformat configured storage, and remove the installation."
        exit 0
    fi

    if [ -z "$mode" ]; then
        echo "Select uninstall mode:"
        echo "  1) Partial uninstall (preserve data)"
        echo "  2) Full uninstall (remove data and reformat storage)"
        read -r -p "Enter selection (1-2): " selection
        case "$selection" in
            1)
                mode="partial"
                ;;
            2)
                mode="full"
                ;;
            *)
                error "Invalid selection"
                ;;
        esac
    fi

    if [ "$dry_run" = true ]; then
        log "DRY RUN mode selected"
        if [ "$mode" = "partial" ]; then
            echo "Would stop ServicePi containers and remove update services while preserving data."
        else
            echo "Would stop ServicePi containers and volumes, remove data, remove update services, reformat configured storage, and remove the installation."
        fi
        exit 0
    fi

    echo ""
    if [ "$mode" = "partial" ]; then
        warning "This will remove ServicePi containers and update automation, but keep data intact."
        if ! confirm "Continue with partial uninstall"; then
            log "Partial uninstall cancelled"
            exit 0
        fi
        partial_uninstall
    else
        full_uninstall
    fi
}

main "$@"
