#!/usr/bin/env bash
# generate-certs.sh - Self-signed certs for development only
set -euo pipefail

DOMAINS=("headscale.ecosynq.local" "landscape.ecosynq.local")
HEADSCALE_CERT_DIR="./headscale/tls"
LANDSCAPE_CERT_DIR="./landscape/ssl"

mkdir -p "$HEADSCALE_CERT_DIR" "$LANDSCAPE_CERT_DIR"

for DOMAIN in "${DOMAINS[@]}"; do
  echo "Generating certificate for $DOMAIN"

  cat > "/tmp/${DOMAIN}.cnf" << EOF
[req]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[req_distinguished_name]
CN = ${DOMAIN}

[v3_req]
basicConstraints = CA:FALSE
keyUsage = nonRepudiation, digitalSignature, keyEncipherment
subjectAltName = @alt_names

[alt_names]
DNS.1 = ${DOMAIN}
DNS.2 = *.${DOMAIN}
IP.1 = 127.0.0.1
EOF

  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout "${HEADSCALE_CERT_DIR}/${DOMAIN}_key.pem" \
    -out "${HEADSCALE_CERT_DIR}/${DOMAIN}_cert.pem" \
    -config "/tmp/${DOMAIN}.cnf"

  cp "${HEADSCALE_CERT_DIR}/${DOMAIN}_key.pem" "${LANDSCAPE_CERT_DIR}/${DOMAIN}_key.pem"
  cp "${HEADSCALE_CERT_DIR}/${DOMAIN}_cert.pem" "${LANDSCAPE_CERT_DIR}/${DOMAIN}_cert.pem"

done

echo "Dev certificates generated. Install proper CA-signed certs for production."
