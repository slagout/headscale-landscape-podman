#!/usr/bin/env bash
# healthcheck.sh - Monitor service health
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
FAIL=0

check_http() {
  local name="$1"
  local url="$2"
  local insecure="${3:-false}"
  local curl_args=(-sf)
  if [ "$insecure" = "true" ]; then
    curl_args=(-ksf)
  fi

  if curl "${curl_args[@]}" "$url" >/dev/null 2>&1; then
    echo -e "${GREEN}OK${NC} $name"
  else
    echo -e "${RED}FAIL${NC} $name"
    FAIL=1
  fi
}

check_pg() {
  local name="$1"
  local container="$2"
  local user="$3"
  local db="$4"

  if podman exec "$container" pg_isready -U "$user" -d "$db" >/dev/null 2>&1; then
    echo -e "${GREEN}OK${NC} $name"
  else
    echo -e "${RED}FAIL${NC} $name"
    FAIL=1
  fi
}

echo "=================================="
echo "  EcoSynQ Service Health Check"
echo "=================================="
echo ""

check_http "Headscale Metrics" "http://localhost:9090/metrics"
check_http "Landscape Compass" "https://localhost:4443/compass" "true"
check_http "RabbitMQ Management" "http://localhost:15672/api/overview"
check_pg "PostgreSQL Headscale" "ecosynq-pg-headscale" "headscale_user" "headscale"
check_pg "PostgreSQL Landscape" "ecosynq-pg-landscape" "landscape_user" "landscape"

echo ""
echo -e "${YELLOW}Container Status${NC}"
podman ps --filter "name=ecosynq" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

echo ""
if [ "$FAIL" -eq 0 ]; then
  echo -e "${GREEN}All checks passed${NC}"
  exit 0
fi

echo -e "${RED}One or more checks failed${NC}"
exit 1
