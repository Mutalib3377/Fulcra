#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu server (Oracle Cloud free ARM server or any VPS).
# Run on the server:
#   curl -fsSL https://raw.githubusercontent.com/Mutalib3377/Fulcra/main/deploy/vps/setup.sh | bash
# It installs Docker and git, turns on automatic security updates, adds swap and
# downloads Fulcra to ~/fulcra. It does not start anything: fill in ~/fulcra/.env first.
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Mutalib3377/Fulcra.git}"
APP_DIR="${APP_DIR:-$HOME/fulcra}"

echo "==> Installing Docker, git and automatic security updates"
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  ca-certificates curl git docker.io docker-compose-v2 unattended-upgrades
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
sudo dpkg-reconfigure -f noninteractive unattended-upgrades

# Swap gives the build some room if memory runs short.
if ! sudo swapon --show | grep -q /swapfile; then
  echo "==> Adding 4 GB of swap"
  sudo fallocate -l 4G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

if [ ! -d "$APP_DIR/.git" ]; then
  echo "==> Downloading Fulcra to $APP_DIR"
  git clone "$REPO_URL" "$APP_DIR"
fi

if [ ! -f "$APP_DIR/.env" ]; then
  cp "$APP_DIR/deploy/vps/env.template" "$APP_DIR/.env"
  chmod 600 "$APP_DIR/.env"
fi

echo
echo "Done. Next:"
echo "  1. Log out and back in (so Docker works without sudo)."
echo "  2. Fill in the settings:  nano $APP_DIR/.env"
echo "  3. Start Fulcra:          $APP_DIR/deploy/vps/update.sh"
