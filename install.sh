#!/bin/bash
set -e

# Detect the directory where this script is located
INSTALL_PATH=$(pwd)
SERVICE_NAME="testbench.service"

echo "--- 1. Configuring Environment ---"

# Create .env based on user input
if [ ! -f .env ]; then
    read -p "Enter the git branch to track [main]: " GIT_BRANCH
    GIT_BRANCH=${GIT_BRANCH:-main}
    
    echo "GIT_BRANCH=$GIT_BRANCH" > .env
    echo "Created .env with GIT_BRANCH=$GIT_BRANCH"
else
    echo ".env already exists, skipping creation."
fi

echo "--- 2. Generating systemd Service ---"
# Generate the service file using the current directory as WorkingDirectory
sudo tee /etc/systemd/system/$SERVICE_NAME <<EOF
[Unit]
Description=Testbench Manager Docker Service
Requires=docker.service
After=docker.service

[Service]
WorkingDirectory=$INSTALL_PATH
Type=oneshot
RemainAfterExit=yes

# Updates images and starts containers
ExecStartPre=/usr/bin/docker compose pull
ExecStart=/usr/bin/docker compose up -d --remove-orphans
ExecStop=/usr/bin/docker compose down

[Install]
WantedBy=multi-user.target
EOF

sudo chmod 644 /etc/systemd/system/$SERVICE_NAME

echo "--- 3. Activating Service ---"
sudo systemctl daemon-reload
sudo systemctl enable $SERVICE_NAME
sudo systemctl start $SERVICE_NAME

echo "------------------------------------------------"
echo "Installation Successful!"
echo "Location: $INSTALL_PATH"
echo "Service:  $SERVICE_NAME"
echo "------------------------------------------------"
