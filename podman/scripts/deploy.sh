#!/usr/bin/env bash
# deploy.sh - Deploy Headscale and Landscape servers with Podman
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/../docker-compose.yaml"
ENV_FILE="${SCRIPT_DIR}/../../.env"
TLS_DIR="${SCRIPT_DIR}/../headscale/tls"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() { echo -e "${BLUE}[DEPLOY]${NC} $1"; }
success() { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERR]${NC} $1" >&2; }

if [ ! -f "$ENV_FILE" ]; then
  error ".env file not found. Create it before deploy."
  exit 1
fi

set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a
log "Environment variables loaded from .env"

log "Setting up Podman network"
bash "${SCRIPT_DIR}/setup-network.sh"

mkdir -p "$TLS_DIR"
if [ ! -f "${TLS_DIR}/headscale_private.key" ]; then
  log "Generating Headscale private key"
  podman run --rm \
    -v "${TLS_DIR}:/etc/headscale/tls" \
    "headscale/headscale:${HEADSCALE_VERSION}" \
    headscale generate private-key --output /etc/headscale/tls/headscale_private.key
  chmod 600 "${TLS_DIR}/headscale_private.key"
  success "Headscale private key generated"
fi

if [ ! -f "${TLS_DIR}/noise_private.key" ]; then
  log "Generating Headscale noise private key"
  podman run --rm \
    -v "${TLS_DIR}:/etc/headscale/tls" \
    "headscale/headscale:${HEADSCALE_VERSION}" \
    headscale generate private-key --output /etc/headscale/tls/noise_private.key
  chmod 600 "${TLS_DIR}/noise_private.key"
  success "Headscale noise key generated"
fi

log "Starting services with Podman Compose"
cd "$(dirname "$COMPOSE_FILE")"
podman compose -f "$COMPOSE_FILE" down --remove-orphans >/dev/null 2>&1 || true

if ! podman compose -f "$COMPOSE_FILE" up -d; then
  error "Failed to start services"
  podman compose -f "$COMPOSE_FILE" logs --tail=200
  exit 1
fi

success "All services started"
log "Current service state"
podman compose -f "$COMPOSE_FILE" ps

log "Attempting to generate Headscale pre-auth key"
if headscale_key=$(podman exec ecosynq-headscale headscale preauthkeys create --reusable --expiration 90d 2>/dev/null); then
  success "Pre-auth key generated"
else
  warn "Could not auto-generate key. Run manually inside container."
  headscale_key="Run: podman exec ecosynq-headscale headscale preauthkeys create --reusable --expiration 90d"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  EcoSynQ Server Deployment Complete    ${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "Headscale Server:"
echo "  URL:    https://${HEADSCALE_DOMAIN}"
echo "  Admin:  http://10.89.0.20:8080"
echo "  Key:    $headscale_key"
echo ""
echo "Landscape Server:"
echo "  URL:    https://${LANDSCAPE_DOMAIN}"
echo "  Admin:  https://10.89.0.50:443"
