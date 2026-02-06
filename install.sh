#!/bin/bash
set -e

INSTALL_PATH=$(pwd)
SERVICE_NAME="testbenchmanager.service"
SERVICE_TEMPLATE="$INSTALL_PATH/systemd/$SERVICE_NAME"
ENV_FILE="$INSTALL_PATH/.env"
AUTO_YES=false

for arg in "$@"; do
    if [ "$arg" = "-y" ]; then
        AUTO_YES=true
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

prompt_value() {
    local prompt="$1"
    local default="$2"
    local reply

    if [ "$AUTO_YES" = true ]; then
        reply="$default"
    else
        read -p "$prompt" reply
        reply=${reply:-$default}
    fi

    echo "$reply"
}

prompt_yes_no() {
    local prompt="$1"
    local default="$2"
    local reply

    if [ "$AUTO_YES" = true ]; then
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

set_env_var() {
    local key="$1"
    local value="$2"

    if [ -f "$ENV_FILE" ] && grep -q "^${key}=" "$ENV_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$ENV_FILE"
    else
        echo "${key}=${value}" >> "$ENV_FILE"
    fi
}

get_env_var() {
    local key="$1"
    if [ -f "$ENV_FILE" ]; then
        local line
        line=$(grep -m1 "^${key}=" "$ENV_FILE" || true)
        echo "${line#*=}"
    fi
}

unset_env_var() {
    local key="$1"
    if [ -f "$ENV_FILE" ]; then
        sed -i "/^${key}=.*/d" "$ENV_FILE"
    fi
}

print_header "Step 1: Configure environment"

if [ -f .env ]; then
    if ! prompt_yes_no ".env already exists. Use it? [Y/n]: " "Y"; then
        rm -f .env
        print_info "Removed existing .env."
    fi
fi

ENV_GIT_BRANCH=$(get_env_var "GIT_BRANCH")
ENV_CLOUDFLARED_FQDN=$(get_env_var "CLOUDFLARED_FQDN")
ENV_COMPOSE_PROFILES=$(get_env_var "COMPOSE_PROFILES")

GIT_BRANCH=$(prompt_value "Enter the git branch to track [${ENV_GIT_BRANCH:-main}]: " "${ENV_GIT_BRANCH:-main}")

if [ ! -f .env ]; then
    echo "GIT_BRANCH=$GIT_BRANCH" > .env
    print_info "Created .env with GIT_BRANCH=$GIT_BRANCH"
else
    set_env_var "GIT_BRANCH" "$GIT_BRANCH"
    print_info "Updated .env with GIT_BRANCH=$GIT_BRANCH"
fi

DEFAULT_CLOUDFLARED="N"
if [[ "$ENV_COMPOSE_PROFILES" == *cloudflared* ]]; then
    DEFAULT_CLOUDFLARED="Y"
fi

if [ "$DEFAULT_CLOUDFLARED" = "Y" ]; then
    if prompt_yes_no "Enable Cloudflared tunnel? [Y/n]: " "Y"; then
        ENABLE_CLOUDFLARED=Y
    else
        ENABLE_CLOUDFLARED=N
    fi
else
    if prompt_yes_no "Enable Cloudflared tunnel? [y/N]: " "N"; then
        ENABLE_CLOUDFLARED=Y
    else
        ENABLE_CLOUDFLARED=N
    fi
fi

if [[ "$ENABLE_CLOUDFLARED" =~ ^[Yy]$ ]]; then
    if [ -n "$ENV_CLOUDFLARED_FQDN" ]; then
        CLOUDFLARED_FQDN=$(prompt_value "Enter the FQDN for the tunnel (e.g. tb.example.com) [${ENV_CLOUDFLARED_FQDN}]: " "$ENV_CLOUDFLARED_FQDN")
    else
        CLOUDFLARED_FQDN=$(prompt_value "Enter the FQDN for the tunnel (e.g. tb.example.com): " "")
    fi
    if [ -z "$CLOUDFLARED_FQDN" ]; then
        print_warn "FQDN is required to configure Cloudflared."
        exit 1
    fi

    set_env_var "COMPOSE_PROFILES" "cloudflared"
    set_env_var "CLOUDFLARED_FQDN" "$CLOUDFLARED_FQDN"

    CLOUDFLARED_DIR="$INSTALL_PATH/cloudflared"
    mkdir -p "$CLOUDFLARED_DIR"
    CLOUDFLARED_DIR_MOUNT=$(resolve_mount_path "$CLOUDFLARED_DIR")
    CLOUDFLARED_MOUNT="${CLOUDFLARED_DIR_MOUNT}:/home/nonroot/.cloudflared"

    print_header "Cloudflared: authenticate"
    MSYS2_ARG_CONV_EXCL="*" docker run --rm \
        -v "$CLOUDFLARED_MOUNT" \
        cloudflare/cloudflared:latest tunnel login

    TUNNEL_NAME="testbenchmanager"
    CLOUDFLARED_CERT="/home/nonroot/.cloudflared/cert.pem"
    print_header "Cloudflared: create tunnel ($TUNNEL_NAME)"
    MSYS2_ARG_CONV_EXCL="*" docker run --rm \
        -v "$CLOUDFLARED_MOUNT" \
        -e TUNNEL_ORIGIN_CERT="$CLOUDFLARED_CERT" \
        cloudflare/cloudflared:latest tunnel create "$TUNNEL_NAME"

    TUNNEL_JSON=$(ls "$CLOUDFLARED_DIR"/*.json 2>/dev/null | head -n 1)
    if [ -z "$TUNNEL_JSON" ]; then
        print_warn "Could not find tunnel credentials JSON in $CLOUDFLARED_DIR"
        exit 1
    fi

    TUNNEL_ID=$(basename "$TUNNEL_JSON" .json)
    set_env_var "CLOUDFLARED_TUNNEL_ID" "$TUNNEL_ID"

    CLOUDFLARED_TEMPLATE="$CLOUDFLARED_DIR/config.template.yml"
    CLOUDFLARED_CONFIG="$CLOUDFLARED_DIR/config.yml"
    if [ ! -f "$CLOUDFLARED_TEMPLATE" ]; then
        print_warn "Missing cloudflared config template: $CLOUDFLARED_TEMPLATE"
        exit 1
    fi

    sed \
        -e "s|{{CLOUDFLARED_TUNNEL_ID}}|$TUNNEL_ID|g" \
        -e "s|{{CLOUDFLARED_FQDN}}|$CLOUDFLARED_FQDN|g" \
        "$CLOUDFLARED_TEMPLATE" > "$CLOUDFLARED_CONFIG"

    print_header "Cloudflared: route DNS"
    MSYS2_ARG_CONV_EXCL="*" docker run --rm \
        -v "$CLOUDFLARED_MOUNT" \
        -e TUNNEL_ORIGIN_CERT="$CLOUDFLARED_CERT" \
        cloudflare/cloudflared:latest tunnel route dns "$TUNNEL_NAME" "$CLOUDFLARED_FQDN"
else
    unset_env_var "COMPOSE_PROFILES"
    unset_env_var "CLOUDFLARED_FQDN"
    unset_env_var "CLOUDFLARED_TUNNEL_ID"
    print_info "Cloudflared disabled."
fi

WINDOWS_ENV=false
print_header "Step 2: Install service"
if is_windows_env; then
    WINDOWS_ENV=true
    print_info "Windows detected. Skipping systemd service install."
else
    if [ ! -f "$SERVICE_TEMPLATE" ]; then
        print_warn "Missing service template: $SERVICE_TEMPLATE"
        exit 1
    fi

    sed "s|{{INSTALL_PATH}}|$INSTALL_PATH|g" "$SERVICE_TEMPLATE" | \
        sudo tee "/etc/systemd/system/$SERVICE_NAME" > /dev/null

    sudo chmod 644 /etc/systemd/system/$SERVICE_NAME

    print_info "Activating systemd service."
    sudo systemctl daemon-reload
    sudo systemctl enable $SERVICE_NAME
    sudo systemctl start $SERVICE_NAME
fi

print_header "Installation complete"
print_info "Location: $INSTALL_PATH"
if [ "$WINDOWS_ENV" = true ]; then
    print_info "Service: not installed (Windows)"
else
    print_info "Service: $SERVICE_NAME"
fi
