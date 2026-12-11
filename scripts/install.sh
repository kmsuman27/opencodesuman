#!/usr/bin/env bash
set -euo pipefail

# Run as root on a fresh Ubuntu/Debian server.
# Usage:
#   sudo DOMAIN=opencode.suwebsolutions.com ADMIN_USER=admin ADMIN_PASSWORD='strongpass' bash scripts/install.sh

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo bash scripts/install.sh" >&2
  exit 1
fi

DOMAIN="${DOMAIN:-opencode.suwebsolutions.com}"
ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
OPENCODE_PORT="${OPENCODE_PORT:-4096}"
PORTAL_PORT="${PORTAL_PORT:-8080}"
APP_USER="${APP_USER:-ubuntu}"
APP_DIR="/home/${APP_USER}/client-demos"

if [[ -z "$ADMIN_PASSWORD" ]]; then
  echo "ADMIN_PASSWORD is required" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates curl git unzip zip python3 python3-flask caddy gnupg

# Install Node.js if missing (needed for opencode npm install)
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y --no-install-recommends nodejs
fi

# Install opencode system-wide
if ! command -v opencode >/dev/null 2>&1; then
  npm install -g opencode-ai
fi
OPENCODE_BIN="$(command -v opencode)"
ln -sf "$OPENCODE_BIN" /usr/local/bin/opencode

# Ensure app user exists (Ubuntu images usually have it)
if ! id "$APP_USER" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "$APP_USER"
fi

mkdir -p "$APP_DIR/projects" "$APP_DIR/zips"
chown -R "$APP_USER:$APP_USER" "/home/${APP_USER}"

# Copy app files from this repo
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
install -m 644 "$SCRIPT_DIR/zip_portal.py" "$APP_DIR/zip_portal.py"
install -m 644 "$SCRIPT_DIR/AGENTS.md" "$APP_DIR/AGENTS.md"
install -m 644 "$SCRIPT_DIR/README.md" "$APP_DIR/README.md" 2>/dev/null || true

# Create env file with secrets (kept out of git)
ADMIN_PASS_HASH="$(caddy hash-password --plaintext "$ADMIN_PASSWORD")"
cat > "$APP_DIR/.env" <<ENV
DOMAIN=${DOMAIN}
ADMIN_USER=${ADMIN_USER}
OPENCODE_PORT=${OPENCODE_PORT}
PORTAL_PORT=${PORTAL_PORT}
DEMO_BASE_DIR=${APP_DIR}
# Caddy handles auth. Portal auth is optional (enable only if you expose portal directly).
# PORTAL_USER=${ADMIN_USER}
# PORTAL_PASSWORD=${ADMIN_PASSWORD}
ENV
chown "$APP_USER:$APP_USER" "$APP_DIR/.env"
chmod 600 "$APP_DIR/.env"

# Write Caddyfile. Hash contains '$' so inject it safely.
# Default: HTTP on :80 so it works immediately by server IP and also by domain.
# For HTTPS after DNS points, set ENABLE_TLS=1.
if [[ "${ENABLE_TLS:-0}" == "1" ]]; then
cat > /etc/caddy/Caddyfile <<CADDY
${DOMAIN} {
	basic_auth /* {
		${ADMIN_USER} __BCRYPT_HASH__
	}
	@zips path /zips /zips/*
	handle @zips {
		reverse_proxy 127.0.0.1:${PORTAL_PORT}
	}
	handle {
		reverse_proxy 127.0.0.1:${OPENCODE_PORT}
	}
}
CADDY
else
cat > /etc/caddy/Caddyfile <<CADDY
:80 {
	basic_auth /* {
		${ADMIN_USER} __BCRYPT_HASH__
	}
	@zips path /zips /zips/*
	handle @zips {
		reverse_proxy 127.0.0.1:${PORTAL_PORT}
	}
	handle {
		reverse_proxy 127.0.0.1:${OPENCODE_PORT}
	}
}
CADDY
fi
python3 - <<PY2
import os
p='/etc/caddy/Caddyfile'
s=open(p).read()
open(p,'w').write(s.replace('__BCRYPT_HASH__', os.environ['HASH']))
PY2

# Keep a reference copy (without secrets) in app dir
install -m 644 "$SCRIPT_DIR/Caddyfile" "$APP_DIR/Caddyfile.reference"

# Install systemd units (adjust user/paths for APP_USER)
for svc in opencode.service zip-portal.service; do
  sed -e "s|User=ubuntu|User=${APP_USER}|g"       -e "s|/home/ubuntu/client-demos|${APP_DIR}|g"       "$SCRIPT_DIR/systemd/$svc" > "/etc/systemd/system/$svc"
done

# Point services at the installed opencode binary
sed -i "s|^ExecStart=.*|ExecStart=${OPENCODE_BIN} serve --hostname 127.0.0.1 --port ${OPENCODE_PORT}|" /etc/systemd/system/opencode.service

systemctl daemon-reload
systemctl enable --now zip-portal.service
systemctl enable --now opencode.service
systemctl enable --now caddy
systemctl reload caddy || systemctl restart caddy

# Basic firewall (optional)
if command -v ufw >/dev/null 2>&1; then
  ufw allow 80/tcp || true
  ufw allow 443/tcp || true
  ufw allow OpenSSH || true
fi

echo
echo "Installed."
if [[ "${ENABLE_TLS:-0}" == "1" ]]; then
  echo "OpenCode: https://${DOMAIN}"
else
  echo "OpenCode: http://${DOMAIN}  (or http://SERVER_IP)"
  echo "Note: DNS not required. After DNS points to this server, rerun with ENABLE_TLS=1 for HTTPS."
fi
echo "ZIPs:     /zips/  (same host)"
echo "Login:    ${ADMIN_USER} / (password you provided)"
echo "Status:   systemctl status opencode zip-portal caddy --no-pager"
