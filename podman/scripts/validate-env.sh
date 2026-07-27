#!/usr/bin/env bash
# validate-env.sh - Validate decrypted runtime env before Podman startup
set -euo pipefail

GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { echo -e "${BLUE}[VALIDATE]${NC} $1"; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "${RED}[ERR]${NC} $1" >&2; }

ENV_FILE="${1:-${TEMP_ENV:-}}"
if [ -z "$ENV_FILE" ]; then
  err "Usage: $0 /path/to/decrypted.env"
  exit 1
fi
if [ ! -f "$ENV_FILE" ]; then
  err "Env file not found: $ENV_FILE"
  exit 1
fi

set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a

FAILED=0

check_required() {
  local var_name="$1"
  if [ -z "${!var_name:-}" ]; then
    err "Missing required variable: $var_name"
    FAILED=1
  else
    ok "Required variable present: $var_name"
  fi
}

check_required HEADSCALE_DOMAIN
check_required HEADSCALE_SECRET_KEY
check_required HEADSCALE_DB_NAME
check_required HEADSCALE_DB_USER
check_required HEADSCALE_DB_PASSWORD
check_required HEADSCALE_DB_HOST
check_required LANDSCAPE_DOMAIN
check_required LANDSCAPE_DB_NAME
check_required LANDSCAPE_DB_USER
check_required LANDSCAPE_DB_PASSWORD
check_required RABBITMQ_USER
check_required RABBITMQ_PASSWORD
check_required SSL_CERT_PATH
check_required SSL_KEY_PATH
check_required PODMAN_NETWORK_NAME
check_required PODMAN_NETWORK_SUBNET
check_required PODMAN_NETWORK_GATEWAY

for pwvar in HEADSCALE_DB_PASSWORD LANDSCAPE_DB_PASSWORD RABBITMQ_PASSWORD; do
  pw="${!pwvar:-}"
  if [ -n "$pw" ] && [ "${#pw}" -lt 12 ]; then
    err "$pwvar must be at least 12 characters"
    FAILED=1
  else
    ok "$pwvar length check passed"
  fi
done

if [ -n "${SSL_CERT_PATH:-}" ] && [ ! -f "$SSL_CERT_PATH" ]; then
  err "SSL certificate file not found: $SSL_CERT_PATH"
  FAILED=1
else
  ok "SSL certificate file exists"
fi

if [ -n "${SSL_KEY_PATH:-}" ] && [ ! -f "$SSL_KEY_PATH" ]; then
  err "SSL key file not found: $SSL_KEY_PATH"
  FAILED=1
else
  ok "SSL key file exists"
fi

if ! command -v podman >/dev/null 2>&1; then
  err "podman is required for network conflict checks"
  FAILED=1
else
  if podman network exists "$PODMAN_NETWORK_NAME"; then
    existing_json="$(podman network inspect "$PODMAN_NETWORK_NAME" --format '{{json .}}' 2>/dev/null || true)"
    existing_subnet="$(echo "$existing_json" | grep -o '"subnet":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)"
    existing_gateway="$(echo "$existing_json" | grep -o '"gateway":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)"

    if [ -n "$existing_subnet" ] && [ "$existing_subnet" != "$PODMAN_NETWORK_SUBNET" ]; then
      err "Existing network $PODMAN_NETWORK_NAME subnet mismatch: $existing_subnet != $PODMAN_NETWORK_SUBNET"
      FAILED=1
    fi
    if [ -n "$existing_gateway" ] && [ "$existing_gateway" != "$PODMAN_NETWORK_GATEWAY" ]; then
      err "Existing network $PODMAN_NETWORK_NAME gateway mismatch: $existing_gateway != $PODMAN_NETWORK_GATEWAY"
      FAILED=1
    fi
    ok "Named network exists and matches configured subnet/gateway"
  fi

  while IFS= read -r net; do
    [ -z "$net" ] && continue
    [ "$net" = "$PODMAN_NETWORK_NAME" ] && continue

    net_json="$(podman network inspect "$net" --format '{{json .}}' 2>/dev/null || true)"
    net_subnet="$(echo "$net_json" | grep -o '"subnet":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)"
    net_gateway="$(echo "$net_json" | grep -o '"gateway":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)"

    if [ -n "$net_subnet" ] && [ "$net_subnet" = "$PODMAN_NETWORK_SUBNET" ]; then
      err "Subnet conflict: $net uses $net_subnet"
      FAILED=1
    fi
    if [ -n "$net_gateway" ] && [ "$net_gateway" = "$PODMAN_NETWORK_GATEWAY" ]; then
      err "Gateway conflict: $net uses $net_gateway"
      FAILED=1
    fi
  done < <(podman network ls --format '{{.Name}}')

  if [ "$FAILED" -eq 0 ]; then
    ok "Podman network conflict checks passed"
  fi
fi

if command -v getent >/dev/null 2>&1 && getent hosts "$HEADSCALE_DOMAIN" >/dev/null 2>&1; then
  ok "Headscale domain resolves: $HEADSCALE_DOMAIN"
elif command -v host >/dev/null 2>&1 && host "$HEADSCALE_DOMAIN" >/dev/null 2>&1; then
  ok "Headscale domain resolves via host lookup: $HEADSCALE_DOMAIN"
elif command -v nslookup >/dev/null 2>&1 && nslookup "$HEADSCALE_DOMAIN" >/dev/null 2>&1; then
  ok "Headscale domain resolves via nslookup: $HEADSCALE_DOMAIN"
elif grep -E "[[:space:]]${HEADSCALE_DOMAIN}([[:space:]]|$)" /etc/hosts >/dev/null 2>&1; then
  ok "Headscale domain found in /etc/hosts: $HEADSCALE_DOMAIN"
else
  err "Headscale domain does not resolve via DNS or /etc/hosts: $HEADSCALE_DOMAIN"
  FAILED=1
fi

if [ "$FAILED" -ne 0 ]; then
  err "Environment validation failed"
  exit 1
fi

ok "Environment validation passed"
