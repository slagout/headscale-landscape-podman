#!/usr/bin/env bash
# setup-network.sh - Create Podman network for EcoSynQ backend
set -euo pipefail

NETWORK_NAME="${PODMAN_NETWORK_NAME:-ecosynq-backend}"
SUBNET="${PODMAN_NETWORK_SUBNET:-10.89.0.0/24}"
GATEWAY="${PODMAN_NETWORK_GATEWAY:-10.89.0.1}"

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[NETWORK]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_error() { echo -e "${RED}[ERR]${NC} $1" >&2; }

if podman network exists "$NETWORK_NAME"; then
  log_info "Network '$NETWORK_NAME' already exists"
  podman network inspect "$NETWORK_NAME"
  log_success "Network configuration verified"
  exit 0
fi

log_info "Creating Podman network: $NETWORK_NAME"
podman network create \
  --driver bridge \
  --subnet "$SUBNET" \
  --gateway "$GATEWAY" \
  --opt mtu=1500 \
  "$NETWORK_NAME" || {
    log_error "Failed to create network"
    exit 1
  }

log_success "Network created successfully"
echo ""
echo "Network Details:"
echo "  Name:    $NETWORK_NAME"
echo "  Subnet:  $SUBNET"
echo "  Gateway: $GATEWAY"
echo ""
podman network inspect "$NETWORK_NAME" --format '{{json .}}' | jq '.'
