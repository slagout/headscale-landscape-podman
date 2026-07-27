#!/usr/bin/env bash
# interactive-secrets-setup.sh - Prompt, validate, encrypt env config with SOPS+age
set -euo pipefail

GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { echo -e "${BLUE}[SETUP]${NC} $1"; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "${RED}[ERR]${NC} $1" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SECRETS_DIR="${SECRETS_DIR:-${PROJECT_ROOT}/secrets}"
ENCRYPTED_ENV="${SECRETS_DIR}/.env.enc"
PLAINTEXT_ENV="${SECRETS_DIR}/.env.plaintext"
KEY_FILE="${SOPS_AGE_KEY_FILE:-/root/.config/sops/age/keys.txt}"

HEADSCALE_ENTRIES=()
LANDSCAPE_ENTRIES=()
NETWORK_ENTRIES=()

if ! command -v sops >/dev/null 2>&1; then
  err "SOPS not installed. Run install-sops-age.sh first."
  exit 1
fi
if ! command -v age >/dev/null 2>&1; then
  err "age not installed. Run install-sops-age.sh first."
  exit 1
fi
if [ ! -f "$KEY_FILE" ]; then
  err "Age key not found at $KEY_FILE"
  exit 1
fi

export SOPS_AGE_KEY_FILE="$KEY_FILE"
mkdir -p "$SECRETS_DIR"
chmod 700 "$SECRETS_DIR"

prompt() {
  local var_name="$1"
  local prompt_text="$2"
  local default_val="${3:-}"
  local is_secret="${4:-false}"
  local validation_regex="${5:-}"
  local validation_msg="${6:-Invalid value}"

  local input=""
  while true; do
    if [ "$is_secret" = "true" ]; then
      read -r -s -p "  ${prompt_text}: " input
      echo ""
    else
      if [ -n "$default_val" ]; then
        read -r -p "  ${prompt_text} [${default_val}]: " input
        input="${input:-$default_val}"
      else
        read -r -p "  ${prompt_text}: " input
      fi
    fi

    if [ -z "$input" ]; then
      warn "Value cannot be empty"
      continue
    fi

    if [ -n "$validation_regex" ] && [[ ! "$input" =~ $validation_regex ]]; then
      warn "$validation_msg"
      continue
    fi

    echo "${var_name}=${input}"
    return
  done
}

prompt_optional() {
  local var_name="$1"
  local prompt_text="$2"
  local default_val="${3:-}"
  local is_secret="${4:-false}"
  local input=""

  if [ "$is_secret" = "true" ]; then
    read -r -s -p "  ${prompt_text}: " input
    echo ""
  else
    if [ -n "$default_val" ]; then
      read -r -p "  ${prompt_text} [${default_val}]: " input
      input="${input:-$default_val}"
    else
      read -r -p "  ${prompt_text}: " input
    fi
  fi

  echo "${var_name}=${input}"
}

prompt_password() {
  local var_name="$1"
  local prompt_text="$2"
  local min_length="${3:-12}"
  local input1=""
  local input2=""

  while true; do
    read -r -s -p "  ${prompt_text}: " input1
    echo ""
    if [ "${#input1}" -lt "$min_length" ]; then
      warn "Password must be at least ${min_length} characters"
      continue
    fi

    read -r -s -p "  Confirm ${prompt_text}: " input2
    echo ""
    if [ "$input1" != "$input2" ]; then
      warn "Passwords do not match"
      continue
    fi

    echo "${var_name}=${input1}"
    return
  done
}

extract_value() {
  local kv="$1"
  echo "${kv#*=}"
}

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  EcoSynQ Encrypted Secrets Setup       ${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

echo -e "${BLUE}--- Headscale ---${NC}"
HEADSCALE_ENTRIES+=("$(prompt HEADSCALE_DOMAIN 'Headscale domain' 'headscale.ecosynq.local')")
HEADSCALE_ENTRIES+=("$(prompt HEADSCALE_PORT 'Headscale HTTPS port' '443')")
HEADSCALE_ENTRIES+=("$(prompt HEADSCALE_INTERNAL_PORT 'Headscale internal port' '8080')")
HEADSCALE_ENTRIES+=("HEADSCALE_LISTEN_ADDR=0.0.0.0")
HEADSCALE_ENTRIES+=("HEADSCALE_SECRET_KEY=$(openssl rand -hex 32)")
HEADSCALE_ENTRIES+=("HEADSCALE_DERP_MAP_URL=https://controlplane.tailscale.com/derpmap/default")
HEADSCALE_ENTRIES+=("$(prompt HEADSCALE_DB_NAME 'Headscale DB name' 'headscale')")
HEADSCALE_ENTRIES+=("$(prompt HEADSCALE_DB_USER 'Headscale DB user' 'headscale_user')")
HEADSCALE_ENTRIES+=("$(prompt_password HEADSCALE_DB_PASSWORD 'Headscale DB password' 12)")
HEADSCALE_ENTRIES+=("HEADSCALE_DB_TYPE=postgres")
HEADSCALE_ENTRIES+=("HEADSCALE_DB_HOST=pg-headscale")
HEADSCALE_ENTRIES+=("HEADSCALE_DB_PORT=5432")
HEADSCALE_ENTRIES+=("HEADSCALE_DB_SSL_MODE=disable")
HEADSCALE_ENTRIES+=("HEADSCALE_DNS_ENABLED=true")
HEADSCALE_ENTRIES+=("HEADSCALE_DNS_BASE_DOMAIN=ecosynq.tailnet")
HEADSCALE_ENTRIES+=("HEADSCALE_DNS_NAMESERVERS=1.1.1.1,8.8.8.8")
HEADSCALE_ENTRIES+=("TAILSCALE_VERSION=1.66.3")
HEADSCALE_ENTRIES+=("HEADSCALE_VERSION=0.22.3")

echo ""
echo -e "${BLUE}--- Landscape ---${NC}"
LANDSCAPE_ENTRIES+=("$(prompt LANDSCAPE_DOMAIN 'Landscape domain' 'landscape.ecosynq.local')")
LANDSCAPE_ENTRIES+=("$(prompt LANDSCAPE_PORT 'Landscape HTTPS port' '4443')")
LANDSCAPE_ENTRIES+=("$(prompt LANDSCAPE_INTERNAL_PORT 'Landscape internal port' '8080')")
LANDSCAPE_ENTRIES+=("$(prompt LANDSCAPE_DB_NAME 'Landscape DB name' 'landscape')")
LANDSCAPE_ENTRIES+=("$(prompt LANDSCAPE_DB_USER 'Landscape DB user' 'landscape_user')")
LANDSCAPE_ENTRIES+=("$(prompt_password LANDSCAPE_DB_PASSWORD 'Landscape DB password' 12)")
LANDSCAPE_ENTRIES+=("LANDSCAPE_DB_TYPE=postgres")
LANDSCAPE_ENTRIES+=("LANDSCAPE_DB_HOST=pg-landscape")
LANDSCAPE_ENTRIES+=("LANDSCAPE_DB_PORT=5432")
LANDSCAPE_ENTRIES+=("LANDSCAPE_DB_SSL_MODE=disable")
LANDSCAPE_ENTRIES+=("RABBITMQ_HOST=rabbitmq")
LANDSCAPE_ENTRIES+=("RABBITMQ_PORT=5672")
LANDSCAPE_ENTRIES+=("$(prompt RABBITMQ_USER 'RabbitMQ user' 'landscape')")
LANDSCAPE_ENTRIES+=("$(prompt_password RABBITMQ_PASSWORD 'RabbitMQ password' 12)")

echo ""
echo -e "${BLUE}--- SSL/TLS ---${NC}"
USE_SELFSIGNED_ENTRY="$(prompt USE_SELFSIGNED_CERTS 'Generate self-signed certs for dev? (yes/no)' 'yes' false '^(yes|no)$' 'Use yes or no')"
USE_SELFSIGNED="$(extract_value "$USE_SELFSIGNED_ENTRY")"

if [ "$USE_SELFSIGNED" = "yes" ]; then
  SSL_CERT="/etc/ssl/certs/ecosynq.crt"
  SSL_KEY="/etc/ssl/private/ecosynq.key"
  log "Generating self-signed cert"
  mkdir -p /etc/ssl/certs /etc/ssl/private
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout "$SSL_KEY" \
    -out "$SSL_CERT" \
    -subj "/C=US/ST=NA/L=NA/O=EcoSynQ/CN=headscale.ecosynq.local" \
    -addext "subjectAltName=DNS:headscale.ecosynq.local,DNS:landscape.ecosynq.local" >/dev/null 2>&1
  chmod 600 "$SSL_KEY"
  ok "Self-signed certificate generated"
else
  SSL_CERT_ENTRY="$(prompt SSL_CERT_PATH 'Path to SSL certificate' '/etc/ssl/certs/ecosynq.crt')"
  SSL_KEY_ENTRY="$(prompt SSL_KEY_PATH 'Path to SSL private key' '/etc/ssl/private/ecosynq.key')"
  SSL_CERT="$(extract_value "$SSL_CERT_ENTRY")"
  SSL_KEY="$(extract_value "$SSL_KEY_ENTRY")"
fi

echo ""
echo -e "${BLUE}--- Podman Network ---${NC}"
NETWORK_ENTRIES+=("PODMAN_NETWORK_NAME=ecosynq-backend")
NETWORK_ENTRIES+=("PODMAN_NETWORK_SUBNET=10.89.0.0/24")
NETWORK_ENTRIES+=("PODMAN_NETWORK_GATEWAY=10.89.0.1")
NETWORK_ENTRIES+=("LOG_LEVEL=info")
NETWORK_ENTRIES+=("PROMETHEUS_ENABLED=true")
NETWORK_ENTRIES+=("GRAFANA_ENABLED=false")

echo ""
echo -e "${BLUE}--- Optional Vogon ProofDB ---${NC}"
read -r -p "  Configure Vogon ProofDB now? (y/N): " CONFIGURE_VOGON
if [[ "$CONFIGURE_VOGON" =~ ^[Yy]$ ]]; then
  NETWORK_ENTRIES+=("$(prompt VOGON_PROOFDB_URL 'Vogon ProofDB URL' 'https://proofdb.tradingnations.cloud')")
  NETWORK_ENTRIES+=("$(prompt_optional VOGON_PROOFDB_TOKEN 'Vogon API token (optional, can set later)' '' true)")
else
  NETWORK_ENTRIES+=("# VOGON_PROOFDB_URL=https://proofdb.tradingnations.cloud")
  NETWORK_ENTRIES+=("# VOGON_PROOFDB_TOKEN=")
fi

cat > "$PLAINTEXT_ENV" << 'EOF'
# EcoSynQ Encrypted Configuration File
# Generated by interactive-secrets-setup.sh
EOF

for entry in "${HEADSCALE_ENTRIES[@]}" "${LANDSCAPE_ENTRIES[@]}" "${NETWORK_ENTRIES[@]}"; do
  echo "$entry" >> "$PLAINTEXT_ENV"
done
echo "SSL_CERT_PATH=$SSL_CERT" >> "$PLAINTEXT_ENV"
echo "SSL_KEY_PATH=$SSL_KEY" >> "$PLAINTEXT_ENV"
chmod 600 "$PLAINTEXT_ENV"

log "Encrypting dotenv with SOPS"
if ! sops --encrypt --input-type dotenv --output-type dotenv "$PLAINTEXT_ENV" > "$ENCRYPTED_ENV"; then
  err "SOPS encryption failed"
  exit 1
fi
chmod 600 "$ENCRYPTED_ENV"

if command -v shred >/dev/null 2>&1; then
  shred -vfz -n 3 "$PLAINTEXT_ENV" >/dev/null 2>&1 || rm -f "$PLAINTEXT_ENV"
else
  rm -f "$PLAINTEXT_ENV"
fi
ok "Plaintext file removed"

DECRYPTED_TMP="${SECRETS_DIR}/.env.validate"
trap 'rm -f "$DECRYPTED_TMP"' EXIT
sops --decrypt --input-type dotenv --output-type dotenv "$ENCRYPTED_ENV" > "$DECRYPTED_TMP"

"${SCRIPT_DIR}/validate-env.sh" "$DECRYPTED_TMP"
ok "Encrypted secrets ready: $ENCRYPTED_ENV"
