#!/usr/bin/env bash
# =============================================================================
# vibe-deploy bootstrap.sh — VPS initialization for Vibe Coding deployment
#
# This script is uploaded and executed by the server-init skill.
# It runs on the remote VPS as root (or via sudo).
#
# What it does:
#   1. Install nginx, certbot, Node.js 22, PM2
#   2. Create restricted "deploy" user (can only rsync + deploy)
#   3. Install deploy-static / deploy-site helper scripts
#   4. Configure nginx defaults + firewall
#   5. Set up downloads directory
#
# Usage (called by skill, not by user directly):
#   sudo bash bootstrap.sh [--domain example.com] [--ssh-port 799]
#
# =============================================================================
set -euo pipefail

# --- Parse arguments ---
DOMAIN=""
SSH_PORT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)  DOMAIN="$2"; shift 2 ;;
    --ssh-port) SSH_PORT="$2"; shift 2 ;;
    *) shift ;;
  esac
done

# --- Colors ---
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
step() { echo -e "${GREEN}[vibe-deploy]${NC} $1"; }
warn() { echo -e "${YELLOW}[vibe-deploy]${NC} $1"; }

# --- Detect OS ---
if ! grep -qi 'ubuntu\|debian' /etc/os-release 2>/dev/null; then
  echo "ERROR: This script only supports Ubuntu/Debian. Detected:"
  cat /etc/os-release | head -3
  exit 1
fi

# =============================================================================
# Step 1: System packages
# =============================================================================
step "Updating system packages..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get upgrade -y -qq

step "Installing nginx..."
apt-get install -y -qq nginx

step "Installing certbot..."
apt-get install -y -qq certbot python3-certbot-nginx

step "Installing essential tools..."
apt-get install -y -qq curl wget rsync ufw git

# --- Node.js 22 ---
if ! command -v node &>/dev/null || [[ "$(node -v | cut -d. -f1 | tr -d v)" -lt 22 ]]; then
  step "Installing Node.js 22..."
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y -qq nodejs
else
  step "Node.js $(node -v) already installed, skipping."
fi

# --- PM2 ---
if ! command -v pm2 &>/dev/null; then
  step "Installing PM2..."
  npm install -g pm2
else
  step "PM2 already installed, skipping."
fi

# =============================================================================
# Step 2: Create restricted deploy user
# =============================================================================
DEPLOY_USER="deploy"
DEPLOY_HOME="/home/$DEPLOY_USER"
DEPLOY_SHELL="/usr/local/bin/deploy-shell"

if id "$DEPLOY_USER" &>/dev/null; then
  step "User '$DEPLOY_USER' already exists, updating configuration..."
else
  step "Creating restricted user '$DEPLOY_USER'..."
  useradd -m -s "$DEPLOY_SHELL" "$DEPLOY_USER"
fi

# Create deploy group (for shared /var/www/ access)
groupadd -f deploy
usermod -aG deploy "$DEPLOY_USER"

# Create .ssh directory for deploy user
mkdir -p "$DEPLOY_HOME/.ssh"
chmod 700 "$DEPLOY_HOME/.ssh"
touch "$DEPLOY_HOME/.ssh/authorized_keys"
chmod 600 "$DEPLOY_HOME/.ssh/authorized_keys"
chown -R "$DEPLOY_USER:$DEPLOY_USER" "$DEPLOY_HOME/.ssh"

# =============================================================================
# Step 3: Install deploy tools
# =============================================================================
step "Installing deploy tools..."

# --- Restricted shell for deploy user ---
cat > "$DEPLOY_SHELL" << 'SHELL_EOF'
#!/usr/bin/env bash
# Restricted shell for deploy user — only allows rsync, deploy, and list
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "vibe-deploy server. Allowed commands: rsync, deploy <name>, list"
  exit 0
fi

# SSH sends commands as: deploy-shell -c "command args..."
CMD="${2:-$1}"

case "$CMD" in
  rsync\ --server*)
    # Allow rsync uploads (triggered by rsync client)
    exec $CMD
    ;;
  "deploy "*)
    PROJECT_NAME="${CMD#deploy }"
    # Sanitize project name
    PROJECT_NAME=$(echo "$PROJECT_NAME" | tr -cd 'a-z0-9-')
    if [[ -z "$PROJECT_NAME" ]]; then
      echo "Error: invalid project name"
      exit 1
    fi
    exec /usr/local/bin/deploy-static "$PROJECT_NAME"
    ;;
  "list"|"list "*)
    echo "Deployed projects:"
    ls -1 /var/www/ 2>/dev/null | grep -v '^html$' | sort
    ;;
  *)
    echo "Error: command not allowed"
    echo "Allowed: rsync upload, deploy <name>, list"
    exit 1
    ;;
esac
SHELL_EOF
chmod +x "$DEPLOY_SHELL"

# --- deploy-static: deploy a static site with nginx + optional SSL ---
cat > /usr/local/bin/deploy-static << 'STATIC_EOF'
#!/usr/bin/env bash
# Deploy a static site: configure nginx virtual host + optional SSL
# Usage: deploy-static <project-name> [source-dir]
set -euo pipefail

PROJECT="$1"
SOURCE="${2:-/var/www/$PROJECT}"

if [[ -z "$PROJECT" ]]; then
  echo "Usage: deploy-static <project-name> [source-dir]"
  exit 1
fi

# Ensure web root exists
mkdir -p "/var/www/$PROJECT"
chown -R deploy:deploy "/var/www/$PROJECT"

# If source dir is different from web root, copy files
if [[ "$SOURCE" != "/var/www/$PROJECT" && -d "$SOURCE" ]]; then
  rsync -a "$SOURCE/" "/var/www/$PROJECT/"
  chown -R deploy:deploy "/var/www/$PROJECT"
fi

# Read domain config if exists
DOMAIN_SUFFIX=""
if [[ -f /etc/vibe-deploy/config ]]; then
  source /etc/vibe-deploy/config
fi

# Determine server_name
if [[ -n "$DOMAIN_SUFFIX" ]]; then
  SERVER_NAME="${PROJECT}.${DOMAIN_SUFFIX}"
else
  SERVER_NAME="_"
fi

# Write nginx config
NGINX_CONF="/etc/nginx/sites-available/$PROJECT"
cat > "$NGINX_CONF" << EOF
server {
    listen 80;
    server_name ${SERVER_NAME};
    root /var/www/${PROJECT};
    index index.html;

    location / {
        try_files \$uri \$uri/ /index.html;
    }
}
EOF

# Enable site
ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/$PROJECT"

# Test and reload nginx
nginx -t && systemctl reload nginx

echo "Deployed: $PROJECT"
if [[ -n "$DOMAIN_SUFFIX" ]]; then
  echo "URL: http://${PROJECT}.${DOMAIN_SUFFIX}"
else
  echo "URL: http://$(hostname -I | awk '{print $1}')  (path: /$PROJECT)"
fi

# Auto SSL if domain is configured and certbot is available
if [[ -n "$DOMAIN_SUFFIX" ]] && command -v certbot &>/dev/null; then
  if [[ ! -f "/etc/letsencrypt/live/${SERVER_NAME}/fullchain.pem" ]]; then
    echo "Requesting SSL certificate..."
    certbot --nginx -d "$SERVER_NAME" --non-interactive --agree-tos \
      -m "admin@${DOMAIN_SUFFIX}" 2>/dev/null && \
      echo "URL: https://${PROJECT}.${DOMAIN_SUFFIX}" || \
      echo "SSL failed (DNS may not be configured yet). HTTP works fine."
  fi
fi
STATIC_EOF
chmod +x /usr/local/bin/deploy-static

# --- deploy-site: deploy a reverse-proxied app ---
cat > /usr/local/bin/deploy-site << 'SITE_EOF'
#!/usr/bin/env bash
# Deploy a reverse-proxied application
# Usage: deploy-site <project-name> <port>
set -euo pipefail

PROJECT="$1"
PORT="${2:-3000}"

if [[ -z "$PROJECT" ]]; then
  echo "Usage: deploy-site <project-name> <port>"
  exit 1
fi

# Read domain config
DOMAIN_SUFFIX=""
if [[ -f /etc/vibe-deploy/config ]]; then
  source /etc/vibe-deploy/config
fi

if [[ -n "$DOMAIN_SUFFIX" ]]; then
  SERVER_NAME="${PROJECT}.${DOMAIN_SUFFIX}"
else
  SERVER_NAME="_"
fi

# Write nginx reverse proxy config
NGINX_CONF="/etc/nginx/sites-available/$PROJECT"
cat > "$NGINX_CONF" << EOF
server {
    listen 80;
    server_name ${SERVER_NAME};

    location / {
        proxy_pass http://127.0.0.1:${PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
    }
}
EOF

ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/$PROJECT"
nginx -t && systemctl reload nginx

echo "Deployed: $PROJECT → localhost:$PORT"
if [[ -n "$DOMAIN_SUFFIX" ]]; then
  echo "URL: http://${PROJECT}.${DOMAIN_SUFFIX}"
  # Auto SSL
  if command -v certbot &>/dev/null; then
    if [[ ! -f "/etc/letsencrypt/live/${SERVER_NAME}/fullchain.pem" ]]; then
      certbot --nginx -d "$SERVER_NAME" --non-interactive --agree-tos \
        -m "admin@${DOMAIN_SUFFIX}" 2>/dev/null && \
        echo "URL: https://${PROJECT}.${DOMAIN_SUFFIX}" || \
        echo "SSL failed. HTTP works fine."
    fi
  fi
else
  echo "URL: http://$(hostname -I | awk '{print $1}'):${PORT}"
fi
SITE_EOF
chmod +x /usr/local/bin/deploy-site

# =============================================================================
# Step 4: Configure nginx + directories
# =============================================================================
step "Configuring nginx..."

# Web root with proper permissions
mkdir -p /var/www
chown root:deploy /var/www
chmod 2775 /var/www  # setgid so new dirs inherit group

# Downloads directory
mkdir -p /var/www/downloads
chown deploy:deploy /var/www/downloads

# Remove default site if it exists
rm -f /etc/nginx/sites-enabled/default

# Create downloads nginx config
cat > /etc/nginx/sites-available/downloads << 'EOF'
server {
    listen 80 default_server;
    root /var/www/downloads;
    autoindex on;
    location / {
        try_files $uri $uri/ =404;
    }
}
EOF
ln -sf /etc/nginx/sites-available/downloads /etc/nginx/sites-enabled/downloads

nginx -t && systemctl reload nginx

# =============================================================================
# Step 5: Server config directory
# =============================================================================
step "Creating config directory..."
mkdir -p /etc/vibe-deploy

# Save domain config if provided
if [[ -n "$DOMAIN" ]]; then
  echo "DOMAIN_SUFFIX=$DOMAIN" > /etc/vibe-deploy/config
  step "Domain configured: *.$DOMAIN"
else
  echo "DOMAIN_SUFFIX=" > /etc/vibe-deploy/config
  step "No domain configured (IP-only mode)"
fi

# =============================================================================
# Step 6: Firewall
# =============================================================================
step "Configuring firewall (ufw)..."
ufw --force reset >/dev/null 2>&1
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow 80/tcp >/dev/null    # HTTP
ufw allow 443/tcp >/dev/null   # HTTPS

# Allow current SSH port
CURRENT_SSH_PORT=$(ss -tlnp | grep sshd | awk '{print $4}' | grep -oP ':\K[0-9]+' | head -1)
CURRENT_SSH_PORT="${CURRENT_SSH_PORT:-22}"
ufw allow "$CURRENT_SSH_PORT/tcp" >/dev/null

# If a new SSH port is specified, allow it too
if [[ -n "$SSH_PORT" && "$SSH_PORT" != "$CURRENT_SSH_PORT" ]]; then
  ufw allow "$SSH_PORT/tcp" >/dev/null
fi

ufw --force enable >/dev/null

# =============================================================================
# Step 7: Deploy a test page
# =============================================================================
step "Deploying test page..."
mkdir -p /var/www/hello
cat > /var/www/hello/index.html << 'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>vibe-deploy</title>
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body { font-family: system-ui, -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; min-height: 100vh; background: #0f172a; color: #e2e8f0; }
    .card { text-align: center; padding: 3rem; }
    h1 { font-size: 2.5rem; margin-bottom: 0.5rem; background: linear-gradient(135deg, #38bdf8, #818cf8); -webkit-background-clip: text; -webkit-text-fill-color: transparent; }
    p { color: #94a3b8; font-size: 1.1rem; margin-top: 0.5rem; }
    .check { font-size: 4rem; margin-bottom: 1rem; }
  </style>
</head>
<body>
  <div class="card">
    <div class="check">&#10003;</div>
    <h1>vibe-deploy</h1>
    <p>Server is ready. Start deploying!</p>
  </div>
</body>
</html>
HTML
chown -R deploy:deploy /var/www/hello
deploy-static hello >/dev/null 2>&1 || true

# =============================================================================
# Done
# =============================================================================
IP=$(hostname -I | awk '{print $1}')
echo ""
echo "============================================"
step "Bootstrap complete!"
echo "============================================"
echo ""
echo "  Server IP:    $IP"
echo "  SSH port:     ${CURRENT_SSH_PORT}"
echo "  Deploy user:  $DEPLOY_USER"
echo "  Web root:     /var/www/"
echo "  Downloads:    /var/www/downloads/"
echo "  Test page:    http://$IP  (or http://$IP/hello/)"
if [[ -n "$DOMAIN" ]]; then
  echo "  Domain:       *.$DOMAIN"
fi
echo ""
echo "  Installed: nginx, certbot, node $(node -v), pm2 $(pm2 -v)"
echo "  Tools:     deploy-static, deploy-site"
echo ""
