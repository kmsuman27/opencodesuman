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

# caddy lives in 'universe' on Ubuntu; enable it on minimal images that omit it
if grep -qs '^ID=ubuntu' /etc/os-release 2>/dev/null; then
  apt-get install -y --no-install-recommends software-properties-common >/dev/null 2>&1 || true
  if add-apt-repository -y universe >/dev/null 2>&1; then
    apt-get update
  fi
fi

apt-get install -y --no-install-recommends \
  ca-certificates curl git unzip zip python3 python3-flask caddy gnupg

# Install Node.js >= 20 + npm if missing/too old (needed for opencode npm install).
# A preinstalled distro node may be < 20 or ship without npm, so check both.
NODE_MAJOR=0
if command -v node >/dev/null 2>&1; then
  NODE_MAJOR="$(node -v | sed -E 's/^v?([0-9]+).*/\1/')"
fi
if ! command -v npm >/dev/null 2>&1 || [[ "${NODE_MAJOR:-0}" -lt 20 ]]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y --no-install-recommends nodejs
fi
hash -r 2>/dev/null || true

# Install OpenCode V2 system-wide (@opencode/cli). The V1 npm package
# (opencode-ai) web UI has a known new-session bug: the agent/model dialog
# keeps an inherited model instead of the selected agent's model, so sending
# a first message prompts/misbehaves even when a model looks selected
# (anomalyco/opencode#38333, fixed in V2). Upgrade in place if V1 is present.
OPENCODE_MAJOR=""
if command -v opencode >/dev/null 2>&1; then
  OPENCODE_MAJOR="$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 | cut -d. -f1 || true)"
fi
if ! [[ "${OPENCODE_MAJOR:-}" =~ ^[0-9]+$ ]] || [[ "${OPENCODE_MAJOR}" -lt 2 ]]; then
  npm install -g @opencode/cli@latest
fi
OPENCODE_BIN="$(command -v opencode || true)"
if [[ -z "$OPENCODE_BIN" ]]; then
  echo "opencode install failed: 'opencode' not found after npm install -g @opencode/cli@latest" >&2
  exit 1
fi
# Point /usr/local/bin/opencode at the real binary for systemd. Skip the link
# when the binary already IS /usr/local/bin/opencode (common with a /usr/local
# npm prefix, and on redeploys where our symlink already exists): `ln -sf X X`
# fails with "are the same file" and would abort the install under set -e.
OPENCODE_REAL="$(readlink -f "$OPENCODE_BIN")"
if [[ "$OPENCODE_REAL" != "/usr/local/bin/opencode" ]]; then
  ln -sf "$OPENCODE_REAL" /usr/local/bin/opencode
fi
OPENCODE_BIN="/usr/local/bin/opencode"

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
chown -R "$APP_USER:$APP_USER" "$APP_DIR"

# Create env file with secrets (kept out of git)
ADMIN_PASS_HASH="$(caddy hash-password --plaintext "$ADMIN_PASSWORD")"
if [[ -z "$ADMIN_PASS_HASH" ]]; then
  echo "Failed to generate Caddy password hash (is caddy installed?)" >&2
  exit 1
fi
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

# The auth directive was renamed in Caddy v2.8.0: older builds (e.g. Ubuntu/
# Debian apt ships caddy 2.6.2) only accept 'basicauth' and reject 'basic_auth'
# with "unrecognized directive: basic_auth". Pick the name from the version.
CADDY_AUTH_DIRECTIVE="basic_auth"
CADDY_VERSION="$(caddy version 2>/dev/null | awk '{print $1}' | sed -E 's/^v//' || true)"
CADDY_MINOR="${CADDY_VERSION#*.}"; CADDY_MINOR="${CADDY_MINOR%%.*}"
if [[ "${CADDY_VERSION%%.*}" == "2" && "$CADDY_MINOR" =~ ^[0-9]+$ && "$CADDY_MINOR" -lt 8 ]]; then
  CADDY_AUTH_DIRECTIVE="basicauth"
fi
echo "Caddy version '${CADDY_VERSION:-unknown}' -> auth directive '${CADDY_AUTH_DIRECTIVE}'"

# Write Caddyfile. Hash contains '$' so inject it safely.
# Default: HTTP on :80 so it works immediately by server IP and also by domain.
# For HTTPS after DNS points, set ENABLE_TLS=1.
if [[ "${ENABLE_TLS:-0}" == "1" ]]; then
cat > /etc/caddy/Caddyfile <<CADDY
${DOMAIN} {
	${CADDY_AUTH_DIRECTIVE} {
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
	${CADDY_AUTH_DIRECTIVE} {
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
# NOTE: the hash must be passed in the environment explicitly. A plain shell
# variable is not exported to python (the old script read os.environ['HASH'],
# which was never set -> KeyError -> install aborted here on every fresh deploy).
HASH="$ADMIN_PASS_HASH" python3 - <<'PY2'
import os
p='/etc/caddy/Caddyfile'
s=open(p).read()
h=os.environ['HASH']
assert h and '__BCRYPT_HASH__' not in h, 'empty/invalid bcrypt hash'
s=s.replace('__BCRYPT_HASH__', h)
assert '__BCRYPT_HASH__' not in s, 'bcrypt hash injection failed'
open(p,'w').write(s)
PY2
if grep -q '__BCRYPT_HASH__' /etc/caddy/Caddyfile; then
  echo "Caddyfile still contains the __BCRYPT_HASH__ placeholder" >&2
  exit 1
fi
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

# Keep a reference copy (without secrets) in app dir
install -m 644 "$SCRIPT_DIR/Caddyfile" "$APP_DIR/Caddyfile.reference"

# Install systemd units (adjust user/paths for APP_USER)
for svc in opencode.service zip-portal.service; do
  sed -e "s|User=ubuntu|User=${APP_USER}|g"       -e "s|/home/ubuntu/client-demos|${APP_DIR}|g"       "$SCRIPT_DIR/systemd/$svc" > "/etc/systemd/system/$svc"
done

# Point services at the installed opencode binary
sed -i "s|^ExecStart=.*|ExecStart=${OPENCODE_BIN} serve --hostname 127.0.0.1 --port ${OPENCODE_PORT}|" /etc/systemd/system/opencode.service

systemctl daemon-reload
systemctl enable zip-portal.service opencode.service
# restart (not just 'enable --now', which is a no-op when already running) so
# redeploys actually pick up the new code, binary and .env
systemctl restart zip-portal.service opencode.service
systemctl enable --now caddy
systemctl reload caddy || systemctl restart caddy

# Verify both services actually come up; fail loudly with logs instead of a
# false "Installed." (expect: HTTP code, or "any" = any response at all)
check_http() {
  local name="$1" url="$2" expect="${3:-200}" code="" i
  for i in $(seq 1 30); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$url" || true)"
    if [[ "$code" == "$expect" ]] || { [[ "$expect" == "any" ]] && [[ -n "$code" && "$code" != "000" ]]; }; then
      echo "OK: ${name} (${url} -> HTTP ${code})"
      return 0
    fi
    sleep 2
  done
  echo "FAILED: ${name} did not respond at ${url} (last HTTP code: ${code:-none})" >&2
  return 1
}
check_http "zip-portal" "http://127.0.0.1:${PORTAL_PORT}/healthz" "200" \
  || { journalctl -u zip-portal.service -n 50 --no-pager >&2; exit 1; }
check_http "opencode" "http://127.0.0.1:${OPENCODE_PORT}/" "any" \
  || { journalctl -u opencode.service -n 50 --no-pager >&2; exit 1; }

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
