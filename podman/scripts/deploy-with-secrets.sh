#!/usr/bin/env bash
# deploy-with-secrets.sh - decrypt env, validate, deploy, then shred runtime plaintext
set -euo pipefail

GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { echo -e "${BLUE}[DEPLOY]${NC} $1"; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "${RED}[ERR]${NC} $1" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SECRETS_DIR="${SECRETS_DIR:-${PROJECT_ROOT}/secrets}"
ENCRYPTED_ENV="${SECRETS_DIR}/.env.enc"
TEMP_ENV="${SECRETS_DIR}/.env.runtime"
KEY_FILE="${SOPS_AGE_KEY_FILE:-/root/.config/sops/age/keys.txt}"
COMPOSE_FILE="${PROJECT_ROOT}/podman/docker-compose.yaml"
VALIDATE_SCRIPT="${SCRIPT_DIR}/validate-env.sh"

export SOPS_AGE_KEY_FILE="$KEY_FILE"

cleanup() {
  if [ -f "$TEMP_ENV" ]; then
    if command -v shred >/dev/null 2>&1; then
      shred -vfz -n 3 "$TEMP_ENV" >/dev/null 2>&1 || rm -f "$TEMP_ENV"
    else
      rm -f "$TEMP_ENV"
    fi
    log "Runtime plaintext secrets removed"
  fi
}
trap cleanup EXIT INT TERM ERR

if ! command -v sops >/dev/null 2>&1; then
  err "SOPS not installed"
  exit 1
fi
if [ ! -f "$ENCRYPTED_ENV" ]; then
  err "Encrypted secrets file not found: $ENCRYPTED_ENV"
  exit 1
fi
if [ ! -f "$KEY_FILE" ]; then
  err "Age key not found: $KEY_FILE"
  exit 1
fi
if [ ! -f "$COMPOSE_FILE" ]; then
  err "Compose file not found: $COMPOSE_FILE"
  exit 1
fi
if [ ! -x "$VALIDATE_SCRIPT" ]; then
  warn "Validator is not executable; trying with bash"
fi

log "Decrypting secrets to runtime env"
mkdir -p "$SECRETS_DIR"
sops --decrypt --input-type dotenv --output-type dotenv "$ENCRYPTED_ENV" > "$TEMP_ENV"
chmod 600 "$TEMP_ENV"

log "Running validation checks before startup"
bash "$VALIDATE_SCRIPT" "$TEMP_ENV"
ok "Validation passed"

log "Ensuring Podman network exists"
set -a
# shellcheck source=/dev/null
source "$TEMP_ENV"
set +a

if ! podman network exists "$PODMAN_NETWORK_NAME"; then
  podman network create --subnet "$PODMAN_NETWORK_SUBNET" --gateway "$PODMAN_NETWORK_GATEWAY" "$PODMAN_NETWORK_NAME"
  ok "Created network: $PODMAN_NETWORK_NAME"
else
  ok "Network exists: $PODMAN_NETWORK_NAME"
fi

log "Starting containers"
cd "${PROJECT_ROOT}/podman"
podman compose -f "$COMPOSE_FILE" --env-file "$TEMP_ENV" down --remove-orphans >/dev/null 2>&1 || true
if ! podman compose -f "$COMPOSE_FILE" --env-file "$TEMP_ENV" up -d; then
  err "Failed to start containers"
  podman compose -f "$COMPOSE_FILE" --env-file "$TEMP_ENV" logs --tail 50
  exit 1
fi
ok "Containers started"

sleep 10
podman compose -f "$COMPOSE_FILE" --env-file "$TEMP_ENV" ps

log "Generating Headscale pre-auth key"
PAK="$(podman exec ecosynq-headscale headscale preauthkeys create --reusable --expiration 90d 2>/dev/null || echo 'Run manually: podman exec ecosynq-headscale headscale preauthkeys create --reusable --expiration 90d')"

echo ""
echo "Headscale: https://${HEADSCALE_DOMAIN}"
echo "Landscape: https://${LANDSCAPE_DOMAIN}"
echo "Pre-auth key: $PAK"
