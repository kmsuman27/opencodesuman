# OpenCode Client-Demo Server

Self-hosted setup that serves:
- `https://opencode.suwebsolutions.com/` -> OpenCode web UI (password protected)
- `https://opencode.suwebsolutions.com/zips/` -> ZIP download/delete portal (same password)

It also works by server IP (HTTP) when DNS is not pointed yet.

## What this deploys
- `opencode serve` on `127.0.0.1:4096` (systemd: `opencode.service`)
- Flask ZIP portal on `127.0.0.1:8080` (systemd: `zip-portal.service`)
- Caddy reverse proxy + basic auth on ports 80/443 (systemd: `caddy`)
- Workspace: `/home/ubuntu/client-demos/{projects,zips}`

## 1) Point DNS (when ready)
Create an `A` record:
- `opencode.suwebsolutions.com` -> `<SERVER_PUBLIC_IP>`

If DNS is not pointed yet, the site still works on `http://<SERVER_PUBLIC_IP>/` (Caddy serves `:80`).

## 2) Fresh server install (Ubuntu/Debian)
SSH into the server, then:

```bash
sudo apt update && sudo apt install -y git
git clone <YOUR_GIT_REPO_URL> opencode-server
cd opencode-server
sudo DOMAIN=opencode.suwebsolutions.com ADMIN_USER=admin ADMIN_PASSWORD='YOUR_STRONG_PASSWORD' bash scripts/install.sh
```

The installer will:
- install deps (caddy, python3-flask, node, zip)
- install `opencode-ai` globally
- copy app files to `/home/ubuntu/client-demos`
- create `/home/ubuntu/client-demos/.env` (secrets, not committed)
- install+start systemd services

## 3) Verify
```bash
sudo systemctl status caddy opencode zip-portal --no-pager
curl -I http://127.0.0.1:4096
curl -I http://127.0.0.1:8080/zips/
```

Open:
- `https://opencode.suwebsolutions.com/` (or `http://SERVER_IP/`)
- `https://opencode.suwebsolutions.com/zips/`

Login with the admin user/password you set.

## 4) How the agent should create demos
Rules live in `/home/ubuntu/client-demos/AGENTS.md` (copied from this repo). Summary:
- Create site: `/home/ubuntu/client-demos/projects/<slug>/index.html` (Tailwind CDN)
- Zip from inside the folder so `index.html` is at ZIP root:
  ```bash
  cd /home/ubuntu/client-demos/projects/<slug> && zip -r /home/ubuntu/client-demos/zips/<slug>.zip .
  ```
- Re-zip the same way after edits to overwrite the ZIP.

## 5) Updating / redeploy
```bash
cd ~/opencode-server
git pull
sudo DOMAIN=opencode.suwebsolutions.com ADMIN_USER=admin ADMIN_PASSWORD='YOUR_STRONG_PASSWORD' bash scripts/install.sh
```

## 6) Notes / security
- Basic auth is enforced by Caddy for the whole site (including `/zips`).
- `.env` contains secrets and is **not** committed. Keep it `chmod 600`.
- OpenCode web gives powerful access to the machine; keep the password strong and only expose 80/443.
- Backups: commit this repo to git; also back up `/home/ubuntu/client-demos/projects` and `.env`.

## Repo layout
- `zip_portal.py` - ZIP list/download/delete app
- `Caddyfile` - reverse proxy + auth config
- `scripts/install.sh` - idempotent installer
- `systemd/*.service` - services
- `AGENTS.md` - agent rules for demo creation
