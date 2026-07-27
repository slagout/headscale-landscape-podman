#!/usr/bin/env bash
# install-sops-age.sh - One-time setup for SOPS + age on Linux hosts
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

if [ "$(id -u)" -ne 0 ]; then
  err "Run as root: sudo bash install-sops-age.sh"
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  err "This installer currently supports Debian/Ubuntu hosts (apt-get required)."
  exit 1
fi

log "Installing age"
if ! command -v age >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq age
  ok "age installed"
else
  ok "age already installed"
fi

log "Installing SOPS"
SOPS_VERSION="3.9.0"
if ! command -v sops >/dev/null 2>&1; then
  ARCH="$(uname -m)"
  case "$ARCH" in
    x86_64) SOPS_ARCH="amd64" ;;
    aarch64) SOPS_ARCH="arm64" ;;
    *) err "Unsupported architecture: $ARCH"; exit 1 ;;
  esac

  curl -fsSL "https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.linux.${SOPS_ARCH}" \
    -o /usr/local/bin/sops
  chmod +x /usr/local/bin/sops
  ok "SOPS installed"
else
  ok "SOPS already installed"
fi

KEY_DIR="/root/.config/sops/age"
KEY_FILE="${KEY_DIR}/keys.txt"

log "Generating age keypair"
if [ ! -f "$KEY_FILE" ]; then
  mkdir -p "$KEY_DIR"
  age-keygen -o "$KEY_FILE"
  chmod 600 "$KEY_FILE"
  ok "Keypair generated"
else
  ok "Keypair already exists"
fi

PUB_KEY="$(grep -o 'age1[a-z0-9]*' "$KEY_FILE" | head -n1)"
if [ -z "$PUB_KEY" ]; then
  err "Could not extract age public key from $KEY_FILE"
  exit 1
fi

SOPS_CONFIG_DIR="/etc/sops"
SOPS_CONFIG="${SOPS_CONFIG_DIR}/.sops.yaml"
mkdir -p "$SOPS_CONFIG_DIR"
cat > "$SOPS_CONFIG" << EOF
creation_rules:
  - path_regex: \\.env\\.enc$
    age: "${PUB_KEY}"
  - path_regex: \\.enc\\.env$
    age: "${PUB_KEY}"
  - path_regex: \\.enc\\.ya?ml$
    age: "${PUB_KEY}"
  - path_regex: \\.enc\\.json$
    age: "${PUB_KEY}"
  - path_regex: ^secrets/.*$
    age: "${PUB_KEY}"
EOF
ok "SOPS config written: $SOPS_CONFIG"

if ! grep -q "SOPS_AGE_KEY_FILE" /root/.bashrc 2>/dev/null; then
  echo "export SOPS_AGE_KEY_FILE=\"${KEY_FILE}\"" >> /root/.bashrc
  ok "Added SOPS_AGE_KEY_FILE to /root/.bashrc"
fi

SECRETS_DIR="/etc/ecosynq/secrets"
mkdir -p "$SECRETS_DIR"
chmod 700 "$SECRETS_DIR"
ok "Secrets directory ready: $SECRETS_DIR"

echo ""
echo "Public key: $PUB_KEY"
echo "Private key: $KEY_FILE"
warn "Back up $KEY_FILE offline. Loss of this key means permanent loss of encrypted secrets."
