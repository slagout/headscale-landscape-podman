# Headscale + Landscape on Podman

A Podman-based deployment stack for:
- Headscale (mesh control plane)
- Ubuntu Landscape Server (fleet management)
- PostgreSQL (dedicated DB per service)
- RabbitMQ (Landscape message bus)
- Optional Caddy reverse proxy

## Project Structure

- .env
- .gitignore
- podman/docker-compose.yaml
- podman/headscale/config.yaml
- podman/headscale/policy.yaml
- podman/headscale/tls/
- podman/landscape/database-init.sql
- podman/landscape/landscape.conf
- podman/landscape/enabled_plugins
- podman/landscape/ssl/
- podman/caddy/Caddyfile
- podman/scripts/setup-network.sh
- podman/scripts/deploy.sh
- podman/scripts/install-sops-age.sh
- podman/scripts/interactive-secrets-setup.sh
- podman/scripts/deploy-with-secrets.sh
- podman/scripts/validate-env.sh
- podman/scripts/install-landscape-native.sh
- podman/scripts/backup.sh
- podman/scripts/healthcheck.sh
- podman/scripts/generate-certs.sh
- podman/systemd/headscale.service
- podman/systemd/landscape.service
- podman/monitoring/prometheus.yaml
- podman/monitoring/grafana-dashboard.json

## Quick Start

1. Copy `.env.example` to `.env` and update secrets/domains.
  - `cp .env.example .env`
2. Create certificates for dev/testing:
   - `cd podman`
   - `./scripts/generate-certs.sh`
3. Deploy:
   - `./podman/scripts/deploy.sh`
4. Verify:
   - `./podman/scripts/healthcheck.sh`
   - `podman compose -f podman/docker-compose.yaml ps`

## Important Notes

- Landscape host mapping defaults to `4443:443` and `8081:8080` to avoid conflict with optional Caddy on `80/443`.
- If you use Caddy, start with profile `proxy`:
  - `podman compose -f podman/docker-compose.yaml --profile proxy up -d`
- For production, replace self-signed certs with CA-signed certificates.
- `podman/headscale/config.yaml` and `podman/landscape/landscape.conf` currently include placeholder values. Align these with `.env` before production rollout.

## Encrypted Secrets Flow (SOPS + age)

1. Install tooling on the Linux host:
  - `sudo bash podman/scripts/install-sops-age.sh`
2. Generate encrypted runtime configuration interactively:
  - `sudo bash podman/scripts/interactive-secrets-setup.sh`
3. Deploy using decrypted temp env (auto-removed on exit):
  - `sudo bash podman/scripts/deploy-with-secrets.sh`

`podman/scripts/validate-env.sh` runs after decryption and before startup to check:
- required env variables
- minimum password length (12+)
- SSL certificate/key file presence
- Podman network conflicts
- Headscale domain resolution via DNS or `/etc/hosts`

## Native Landscape Install

The manual Landscape docs install the application server on the host, not in a container. For this repository, `podman/scripts/install-landscape-native.sh` automates the host-side Landscape install while keeping Podman-managed Headscale separate.

Important: the script defaults Landscape HTTPS to `4443` so it does not collide with Headscale on `443`. If you want both services on `443`, put a reverse proxy in front and move one of the services off the host port.

To make Landscape available on a Headscale address, the installer also joins the Landscape host to your tailnet when `LANDSCAPE_TAILSCALE_ENABLE=yes`. It uses the auth key from `LANDSCAPE_TAILSCALE_AUTHKEY` and registers the node as `LANDSCAPE_TAILSCALE_HOSTNAME`.

## Common Commands

- Start core stack:
  - `podman compose -f podman/docker-compose.yaml up -d`
- Start stack with Caddy:
  - `podman compose -f podman/docker-compose.yaml --profile proxy up -d`
- Stop stack:
  - `podman compose -f podman/docker-compose.yaml down`
- Tail service logs:
  - `podman compose -f podman/docker-compose.yaml logs -f headscale`
- Backup databases:
  - `./podman/scripts/backup.sh`
