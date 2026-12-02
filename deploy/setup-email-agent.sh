#!/usr/bin/env bash
# Provision the StarVoniq Client Inquiry Agent landing host.
# Idempotent: safe to re-run after edits to index.html or the nginx config.
set -euo pipefail

APP_DIR=/var/www/email-agent
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Base packages"
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold upgrade
sudo timedatectl set-timezone Africa/Nairobi

echo "==> Swap (2 GB)"
if ! sudo swapon --show | grep -q '/swapfile'; then
  sudo fallocate -l 2G /swapfile || sudo dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
  sudo sysctl -w vm.swappiness=10
  grep -q '^vm.swappiness' /etc/sysctl.conf || echo 'vm.swappiness=10' | sudo tee -a /etc/sysctl.conf
fi

echo "==> nginx + tooling"
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  nginx git curl ca-certificates unattended-upgrades iptables-persistent

echo "==> Node.js 22 LTS"
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
  sudo apt-get install -y nodejs
fi
node -v

echo "==> Landing page"
sudo mkdir -p "$APP_DIR"
sudo install -m 644 "$HERE/index.html" "$APP_DIR/index.html"
sudo install -m 644 "$HERE/health.txt" "$APP_DIR/health.txt"
sudo install -m 644 "$HERE/nginx-email-agent.conf" /etc/nginx/sites-available/email-agent
sudo ln -sfn /etc/nginx/sites-available/email-agent /etc/nginx/sites-enabled/email-agent
sudo rm -f /etc/nginx/sites-enabled/default

echo "==> Firewall (iptables; OCI security list already allows 22/80/443)"
for p in 80 443; do
  if ! sudo iptables -C INPUT -p tcp --dport "$p" -j ACCEPT 2>/dev/null; then
    sudo iptables -I INPUT 1 -p tcp --dport "$p" -j ACCEPT
  fi
done
sudo netfilter-persistent save || true

echo "==> Reload nginx"
sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl reload nginx

echo "==> Verify"
curl -fsS http://127.0.0.1/health
curl -fsS -o /dev/null -w "index HTTP %{http_code}\n" http://127.0.0.1/
echo "==> Done"
