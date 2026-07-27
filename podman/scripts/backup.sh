#!/usr/bin/env bash
# backup.sh - Backup Postgres databases and selected service config
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="${SCRIPT_DIR}/../../backups/$(date +%Y%m%d-%H%M%S)"
ENV_FILE="${SCRIPT_DIR}/../../.env"

if [ ! -f "$ENV_FILE" ]; then
  echo "Missing .env file"
  exit 1
fi

set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a

mkdir -p "$BACKUP_DIR"

echo "Backing up Headscale Postgres"
podman exec ecosynq-pg-headscale pg_dump -U "$HEADSCALE_DB_USER" "$HEADSCALE_DB_NAME" > "$BACKUP_DIR/headscale.sql"

echo "Backing up Landscape Postgres"
podman exec ecosynq-pg-landscape pg_dump -U "$LANDSCAPE_DB_USER" "$LANDSCAPE_DB_NAME" > "$BACKUP_DIR/landscape.sql"

echo "Saving runtime state"
podman ps --format '{{.Names}} {{.Image}} {{.Status}}' > "$BACKUP_DIR/containers.txt"

echo "Backup complete: $BACKUP_DIR"
