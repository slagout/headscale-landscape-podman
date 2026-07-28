#!/usr/bin/env bash
# install-landscape-native.sh - Native Landscape install that coexists with Podman Headscale
# Default HTTPS port is 4443 so it does not collide with Headscale on 443.
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() { echo -e "${BLUE}[LANDSCAPE]${NC} $1"; }
ok() { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err() { echo -e "${RED}[ERR]${NC} $1" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENV_FILE="${LANDSCAPE_ENV_FILE:-${PROJECT_ROOT}/.env}"

if [ "$(id -u)" -ne 0 ]; then
  err "Run this script with sudo or as root"
  exit 1
fi

if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck source=/dev/null
  source "$ENV_FILE"
  set +a
  ok "Loaded environment from $ENV_FILE"
else
  warn ".env not found at $ENV_FILE; falling back to interactive prompts"
fi

require_value() {
  local var_name="$1"
  local prompt_text="$2"
  local default_value="${3:-}"
  local current_value="${!var_name:-}"

  if [ -n "$current_value" ] && [[ "$current_value" != CHANGE_ME_* ]] && [[ "$current_value" != YOUR_* ]]; then
    return
  fi

  if [ -n "$default_value" ]; then
    read -r -p "${prompt_text} [${default_value}]: " current_value
    current_value="${current_value:-$default_value}"
  else
    read -r -p "${prompt_text}: " current_value
  fi

  export "$var_name=$current_value"
}

if ! command -v apt-get >/dev/null 2>&1; then
  err "apt-get is required"
  exit 1
fi

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-}")"
case "$CODENAME" in
  jammy)
    POSTGRES_PKGS="postgresql postgresql-14-debversion postgresql-plpython3-14 postgresql-contrib"
    ;;
  noble)
    POSTGRES_PKGS="postgresql postgresql-16-debversion postgresql-plpython3-16 postgresql-contrib"
    ;;
  resolute)
    POSTGRES_PKGS="postgresql postgresql-18-debversion postgresql-plpython3-18 postgresql-contrib"
    ;;
  *)
    warn "Unrecognized Ubuntu codename '$CODENAME'; defaulting to PostgreSQL 16 packages"
    POSTGRES_PKGS="postgresql postgresql-16-debversion postgresql-plpython3-16 postgresql-contrib"
    ;;
esac

LANDSCAPE_DOMAIN="${LANDSCAPE_DOMAIN:-landscape.ecosynq.local}"
HEADSCALE_DOMAIN="${HEADSCALE_DOMAIN:-headscale.ecosynq.local}"
LANDSCAPE_PORT="${LANDSCAPE_PORT:-4443}"
LANDSCAPE_PUBLIC_URL="https://${LANDSCAPE_DOMAIN}:${LANDSCAPE_PORT}"
LANDSCAPE_PPA="${LANDSCAPE_PPA:-ppa:landscape/latest-stable}"
RABBITMQ_USER="${RABBITMQ_USER:-landscape}"
PODMAN_HEADSCALE_PORT="${HEADSCALE_PORT:-443}"
LANDSCAPE_TAILSCALE_ENABLE="${LANDSCAPE_TAILSCALE_ENABLE:-yes}"
LANDSCAPE_TAILSCALE_HOSTNAME="${LANDSCAPE_TAILSCALE_HOSTNAME:-landscape}"
LANDSCAPE_TAILSCALE_LOGIN_SERVER="${LANDSCAPE_TAILSCALE_LOGIN_SERVER:-https://${HEADSCALE_DOMAIN}}"
LANDSCAPE_TAILSCALE_AUTHKEY="${LANDSCAPE_TAILSCALE_AUTHKEY:-}"

require_value LANDSCAPE_DB_PASSWORD "Landscape database password"
require_value RABBITMQ_PASSWORD "RabbitMQ password"
require_value HEADSCALE_DB_USER "Headscale DB user" "headscale_user"
require_value HEADSCALE_DB_PASSWORD "Headscale DB password"
require_value HEADSCALE_SECRET_KEY "Headscale secret key"
if [ "$LANDSCAPE_TAILSCALE_ENABLE" = "yes" ] && [ -z "$LANDSCAPE_TAILSCALE_AUTHKEY" ]; then
  read -r -s -p "Headscale auth key for the Landscape host: " LANDSCAPE_TAILSCALE_AUTHKEY
  echo ""
fi

SSL_CERT_PATH="${SSL_CERT_PATH:-/etc/ssl/certs/ecosynq.crt}"
SSL_KEY_PATH="${SSL_KEY_PATH:-/etc/ssl/private/ecosynq.key}"
LANDSCAPE_DB_USER="${LANDSCAPE_DB_USER:-landscape_user}"
LANDSCAPE_DB_NAME="${LANDSCAPE_DB_NAME:-landscape}"
LANDSCAPE_SUPERUSER="${LANDSCAPE_SUPERUSER:-landscape_superuser}"
LANDSCAPE_SUPERUSER_PASSWORD="${LANDSCAPE_SUPERUSER_PASSWORD:-}"
if [ -z "$LANDSCAPE_SUPERUSER_PASSWORD" ] || [[ "$LANDSCAPE_SUPERUSER_PASSWORD" == CHANGE_ME_* ]]; then
  read -r -s -p "Landscape superuser password (no @ character): " LANDSCAPE_SUPERUSER_PASSWORD
  echo ""
fi

log "Installing required packages"
apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg lsb-release software-properties-common openssl ${POSTGRES_PKGS} rabbitmq-server apache2 landscape-server
ok "Base packages installed"

if command -v pro >/dev/null 2>&1; then
  if ! pro status --format json 2>/dev/null | grep -q '"attached": true'; then
    warn "Ubuntu Pro is not attached. Landscape docs recommend attaching a Pro token for production."
  else
    ok "Ubuntu Pro is attached"
  fi
fi

log "Adding Landscape package archive"
add-apt-repository -y "$LANDSCAPE_PPA"
apt-get update -qq

log "Ensuring SSL certificates exist"
mkdir -p /etc/ssl/certs /etc/ssl/private
if [ ! -f "$SSL_CERT_PATH" ] || [ ! -f "$SSL_KEY_PATH" ]; then
  warn "SSL cert or key missing; generating a self-signed certificate for development"
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout "$SSL_KEY_PATH" \
    -out "$SSL_CERT_PATH" \
    -subj "/C=US/ST=NA/L=NA/O=EcoSynQ/CN=${LANDSCAPE_DOMAIN}" \
    -addext "subjectAltName=DNS:${LANDSCAPE_DOMAIN},DNS:${HEADSCALE_DOMAIN}" >/dev/null 2>&1
  chmod 600 "$SSL_KEY_PATH"
else
  ok "SSL certificate files already exist"
fi

log "Creating PostgreSQL superuser for Landscape"
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${LANDSCAPE_SUPERUSER}'" | grep -q 1; then
  sudo -u postgres createuser --createdb --createrole --superuser --pwprompt "$LANDSCAPE_SUPERUSER"
else
  warn "PostgreSQL role ${LANDSCAPE_SUPERUSER} already exists"
fi

log "Configuring PostgreSQL access for Landscape"
PG_MAJOR="$(psql -V | awk '{print $3}' | cut -d. -f1)"
PG_HBA="/etc/postgresql/${PG_MAJOR}/main/pg_hba.conf"
PG_CONF="/etc/postgresql/${PG_MAJOR}/main/postgresql.conf"
if ! grep -q "${LANDSCAPE_SUPERUSER}" "$PG_HBA"; then
  cat <<EOF >> "$PG_HBA"
host all ${LANDSCAPE_DB_USER},landscape_maintenance,${LANDSCAPE_SUPERUSER} 127.0.0.1/32 md5
host all ${LANDSCAPE_DB_USER},landscape_maintenance,${LANDSCAPE_SUPERUSER} ::1/128 md5
EOF
fi
sed -i "s/^#\?listen_addresses = .*/listen_addresses = '*'/'" "$PG_CONF" || true
if ! grep -q '^listen_addresses = '\''*'\''' "$PG_CONF"; then
  echo "listen_addresses = '*'" >> "$PG_CONF"
fi
systemctl restart postgresql
ok "PostgreSQL configured"

log "Configuring RabbitMQ"
if ! rabbitmqctl list_users | awk '{print $1}' | grep -qx "$RABBITMQ_USER"; then
  rabbitmqctl add_user "$RABBITMQ_USER" "$RABBITMQ_PASSWORD"
fi
rabbitmqctl add_vhost landscape || true
rabbitmqctl set_permissions -p landscape "$RABBITMQ_USER" ".*" ".*" ".*"
rabbitmqctl add_vhost landscape-hostagent || true
rabbitmqctl set_permissions -p landscape-hostagent "$RABBITMQ_USER" ".*" ".*" ".*"
mkdir -p /etc/rabbitmq
cat > /etc/rabbitmq/rabbitmq-env.conf <<EOF
NODE_IP_ADDRESS=127.0.0.1
EOF
systemctl restart rabbitmq-server
ok "RabbitMQ configured"

log "Writing Landscape service configuration"
mkdir -p /etc/landscape /etc/default /etc/apache2/sites-available
cat > /etc/landscape/service.conf <<EOF
[stores]
host = 127.0.0.1
port = 5432
name = ${LANDSCAPE_DB_NAME}
user = ${LANDSCAPE_DB_USER}
password = ${LANDSCAPE_DB_PASSWORD}

[broker]
host = 127.0.0.1
port = 5672
user = ${RABBITMQ_USER}
password = ${RABBITMQ_PASSWORD}
vhost = landscape

[schema]
store_user = ${LANDSCAPE_SUPERUSER}
store_password = ${LANDSCAPE_SUPERUSER_PASSWORD}

[landscape]
secret-token = $(openssl rand -base64 64 | tr -d '\n')
allowed_interfaces = localhost 127.0.0.1 ::1
EOF
chmod 600 /etc/landscape/service.conf
cat > /etc/default/landscape-server <<'EOF'
RUN_ALL="yes"
UPGRADE_SCHEMA="yes"
EOF
ok "Landscape service.conf written"

if [ "$LANDSCAPE_TAILSCALE_ENABLE" = "yes" ]; then
  log "Installing Tailscale client so Landscape is reachable on the tailnet"
  if ! command -v tailscale >/dev/null 2>&1; then
    curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${CODENAME}.noarmor.gpg" \
      | gpg --dearmor -o /usr/share/keyrings/tailscale-archive-keyring.gpg
    cat > /etc/apt/sources.list.d/tailscale.list <<EOF
deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/ubuntu ${CODENAME} main
EOF
    apt-get update -qq
    apt-get install -y -qq tailscale
  fi
  systemctl enable --now tailscaled
  tailscale up \
    --login-server "$LANDSCAPE_TAILSCALE_LOGIN_SERVER" \
    --authkey "$LANDSCAPE_TAILSCALE_AUTHKEY" \
    --hostname "$LANDSCAPE_TAILSCALE_HOSTNAME" \
    --accept-dns=false \
    --accept-routes=false
  ok "Tailscale host joined as ${LANDSCAPE_TAILSCALE_HOSTNAME}"
fi

log "Running Landscape bootstrap"
setup-landscape-server

log "Configuring Apache on port ${LANDSCAPE_PORT} to avoid Headscale collision on ${PODMAN_HEADSCALE_PORT}"
cat > /etc/apache2/sites-available/landscape.conf <<EOF
Listen ${LANDSCAPE_PORT}

<VirtualHost *:${LANDSCAPE_PORT}>
    ServerName ${LANDSCAPE_DOMAIN}
    ServerAdmin webmaster@${LANDSCAPE_DOMAIN}
    ErrorLog /var/log/apache2/landscape_error.log
    CustomLog /var/log/apache2/landscape_access.log combined
    DocumentRoot /opt/canonical/landscape/canonical/landscape

    SSLEngine On
    SSLCertificateFile ${SSL_CERT_PATH}
    SSLCertificateKeyFile ${SSL_KEY_PATH}
    SSLProtocol all -SSLv3 -SSLv2 -TLSv1
    SSLHonorCipherOrder On
    SSLCompression Off
    ProxyTimeout 305

    ProxyRequests off
    ProxyPreserveHost on
    ProxyVia on

    <Directory "/">
      Options +Indexes
      Require all granted
      ErrorDocument 403 /offline/unauthorized.html
      ErrorDocument 404 /offline/notfound.html
    </Directory>

    Alias /offline /opt/canonical/landscape/canonical/landscape/offline
    Alias /static /opt/canonical/landscape/canonical/static
    Alias /repository /var/lib/landscape/landscape-repository
    Alias /config /opt/canonical/landscape/apacheroot
    Alias /hash-id-databases /var/lib/landscape/hash-id-databases

    ProxyPass /robots.txt !
    ProxyPass /favicon.ico !
    ProxyPass /offline !
    ProxyPass /static !

    RewriteEngine On
    RewriteRule ^/r/([^/]+)/(.*) /$2
    RewriteRule ^/ping$ http://localhost:8070/ping [P]
    RewriteRule ^/message-system http://localhost:8090/++vh++https:${LANDSCAPE_DOMAIN}:${LANDSCAPE_PORT}/++/ [P,L]
    RewriteRule ^/ajax http://localhost:9090/ [P,L]
    RewriteRule ^/combo(.*) http://localhost:8080/combo$1 [P,L]
    RewriteRule ^/api/(.*) http://localhost:9080/api/$1 [P,L]
    RewriteRule ^/attachment/(.*) http://localhost:8090/attachment/$1 [P,L]
    RewriteRule ^/upload/(.*) http://localhost:9100/$1 [P,L]
    RewriteRule ^/(new_dashboard.*) http://localhost:8080/$1 [P,L]
    RewriteRule ^/(assets.*) http://localhost:8080/$1 [P,L]
    RewriteCond %{REQUEST_URI} !^/robots.txt$
    RewriteCond %{REQUEST_URI} !^/favicon.ico$
    RewriteCond %{REQUEST_URI} !^/offline/
    RewriteCond %{REQUEST_URI} !^/(r/[^/]+/)?static/
    RewriteCond %{REQUEST_URI} !^/config/
    RewriteCond %{REQUEST_URI} !^/hash-id-databases/
    RewriteRule ^/(.*) http://localhost:8080/++vh++https:${LANDSCAPE_DOMAIN}:${LANDSCAPE_PORT}/++/$1 [P]

    <Location "/static">
      Header always append X-Frame-Options SAMEORIGIN
    </Location>

    <Location "/r">
      FileETag none
      ExpiresActive on
      ExpiresDefault "access plus 10 years"
      Header append Cache-Control "public"
    </Location>
</VirtualHost>
EOF

a2enmod rewrite proxy proxy_http ssl headers expires proxy_http2 >/dev/null
a2dissite 000-default >/dev/null 2>&1 || true
a2ensite landscape.conf >/dev/null
systemctl restart apache2
ok "Apache configured and restarted on port ${LANDSCAPE_PORT}"

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Landscape Native Install Complete      ${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Landscape URL: ${LANDSCAPE_PUBLIC_URL}"
echo "Headscale URL:  https://${HEADSCALE_DOMAIN}:${PODMAN_HEADSCALE_PORT}"
if [ "$LANDSCAPE_TAILSCALE_ENABLE" = "yes" ]; then
  echo "Tailnet host:   ${LANDSCAPE_TAILSCALE_HOSTNAME}"
  echo "Tailnet IP:     $(tailscale ip -4 2>/dev/null | head -n1 || true)"
fi
echo ""
echo "Next steps:"
echo "  1. Visit ${LANDSCAPE_PUBLIC_URL} or the tailnet IP and create the first user"
echo "  2. Install/configure Landscape Client on managed machines"
echo "  3. Access Landscape over the tailnet using its Tailscale IP or hostname"
