#!/bin/bash
set -e

SERVICE_NAME="testbench.service"
INSTALL_PATH=$(pwd)

echo "--- 1. Stopping and Removing Containers ---"
if command -v docker &> /dev/null && [ -f "docker-compose.yml" ]; then
    docker compose down --volumes || echo "Containers already stopped or removed."
fi

echo "--- 2. Disabling systemd Service ---"
sudo systemctl stop $SERVICE_NAME || true
sudo systemctl disable $SERVICE_NAME || true

echo "--- 3. Removing Service Definition ---"
if [ -f "/etc/systemd/system/$SERVICE_NAME" ]; then
    sudo rm "/etc/systemd/system/$SERVICE_NAME"
    sudo systemctl daemon-reload
    echo "Removed /etc/systemd/system/$SERVICE_NAME"
fi

echo "------------------------------------------------"
echo "Uninstallation Complete!"
echo "Note: The repository folder at $INSTALL_PATH was not deleted."
