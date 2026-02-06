#!/bin/bash
set -e

SERVICE_NAME="testbenchmanager.service"
INSTALL_PATH=$(pwd)
ENV_FILE="$INSTALL_PATH/.env"
AUTO_YES=false
UNINSTALL_ALL=false

for arg in "$@"; do
    if [ "$arg" = "-y" ]; then
        AUTO_YES=true
    fi
    if [ "$arg" = "--uninstall-all" ]; then
        UNINSTALL_ALL=true
    fi
done

print_header() {
    echo ""
    echo "==> $1"
}

print_info() {
    echo " - $1"
}

print_warn() {
    echo " ! $1"
}

is_windows_env() {
    [ -n "$MSYSTEM" ] || [[ "$(uname -s)" =~ MINGW|MSYS|CYGWIN ]]
}

resolve_mount_path() {
    local path="$1"
    if is_windows_env && command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$path"
    else
        echo "$path"
    fi
}

prompt_yes_no() {
    local prompt="$1"
    local default="$2"
    local reply

    if [ "$UNINSTALL_ALL" = true ]; then
        reply="Y"
    elif [ "$AUTO_YES" = true ]; then
        reply="$default"
    else
        read -p "$prompt" reply
        reply=${reply:-$default}
    fi

    if [[ "$reply" =~ ^[Yy]$ ]]; then
        return 0
    fi
    return 1
}

get_env_var() {
    local key="$1"
    if [ -f "$ENV_FILE" ]; then
        local line
        line=$(grep -m1 "^${key}=" "$ENV_FILE" || true)
        echo "${line#*=}" | tr -d '\r'
    fi
}

print_header "Step 1: Stop and remove containers"
if command -v docker &> /dev/null; then
    docker compose down --volumes || echo "Containers already stopped or removed."
fi

CLOUDFLARED_DIR="$INSTALL_PATH/cloudflared"
CLOUDFLARED_TUNNEL_ID=$(get_env_var "CLOUDFLARED_TUNNEL_ID")
CLOUDFLARED_CERT="$CLOUDFLARED_DIR/cert.pem"

if [ -n "$CLOUDFLARED_TUNNEL_ID" ] || [ -f "$CLOUDFLARED_CERT" ]; then
    CLOUDFLARED_DIR_MOUNT=$(resolve_mount_path "$CLOUDFLARED_DIR")
    CLOUDFLARED_MOUNT="${CLOUDFLARED_DIR_MOUNT}:/home/nonroot/.cloudflared"

    if prompt_yes_no "Remove Cloudflare tunnel (and local tunnel credentials)? [y/N]: " "N"; then
        if [ -n "$CLOUDFLARED_TUNNEL_ID" ]; then
            MSYS2_ARG_CONV_EXCL="*" docker run --rm \
                -v "$CLOUDFLARED_MOUNT" \
                -e TUNNEL_ORIGIN_CERT="/home/nonroot/.cloudflared/cert.pem" \
                cloudflare/cloudflared:latest tunnel delete -f "$CLOUDFLARED_TUNNEL_ID"

            print_warn "Cloudflare DNS routes are not removed automatically."
            print_warn "Remove routes in the Cloudflare dashboard if needed."

            rm -f "$CLOUDFLARED_DIR/$CLOUDFLARED_TUNNEL_ID.json"
            rm -f "$CLOUDFLARED_DIR/config.yml"
        else
            print_info "No CLOUDFLARED_TUNNEL_ID found in .env. Skipping tunnel delete."
        fi
    fi

    if prompt_yes_no "Remove Cloudflare cert (cert.pem)? [y/N]: " "N"; then
        rm -f "$CLOUDFLARED_CERT"
        print_info "Removed Cloudflare certificate."
    fi
fi

print_header "Step 2: Remove service"
if is_windows_env; then
    print_info "Windows detected. Skipping systemd service removal."
else
    sudo systemctl stop $SERVICE_NAME || true
    sudo systemctl disable $SERVICE_NAME || true

    print_info "Removing systemd service definition."
    if [ -f "/etc/systemd/system/$SERVICE_NAME" ]; then
        sudo rm "/etc/systemd/system/$SERVICE_NAME"
        sudo systemctl daemon-reload
        print_info "Removed /etc/systemd/system/$SERVICE_NAME"
    fi
fi

print_header "Uninstallation complete"
print_info "Repository folder was not deleted: $INSTALL_PATH"
