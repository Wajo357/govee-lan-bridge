#!/usr/bin/env bash
set -e

echo "=== Govee LAN Bridge & UDP 4002 Relay Installer ==="
INSTALL_DIR="${HOME}/govee-lan-bridge"
CURRENT_USER="$(whoami)"
RAW_BASE="https://raw.githubusercontent.com/Wajo357/govee-lan-bridge/main"

mkdir -p "${INSTALL_DIR}"

if ! command -v python3 >/dev/null 2>&1; then
  echo "Installing Python 3..."
  sudo apt-get update && sudo apt-get install -y python3
fi

if [ ! -f "${INSTALL_DIR}/govee_relay.py" ]; then
  echo "Downloading govee_relay.py..."
  curl -fsSL "${RAW_BASE}/govee_relay.py" -o "${INSTALL_DIR}/govee_relay.py"
fi

chmod +x "${INSTALL_DIR}/govee_relay.py"

sudo tee /etc/systemd/system/govee-relay.service > /dev/null << SERVICE
[Unit]
Description=Govee LAN UDP 4002 Discovery & Status Relay
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${CURRENT_USER}
WorkingDirectory=${INSTALL_DIR}
ExecStart=/usr/bin/python3 ${INSTALL_DIR}/govee_relay.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICE

sudo systemctl daemon-reload
sudo systemctl enable --now govee-relay.service
sleep 2

echo ""
echo "=== Verifying Govee Relay Service ==="
sudo systemctl status govee-relay.service --no-pager -l | head -n 10
echo ""
echo "Discovered Govee devices on LAN:"
curl -s localhost:5056/api/scan || true
echo ""
echo ""
echo "Done! Next step: Open the SmartThings app -> '+' -> Add device -> Scan for nearby devices."
