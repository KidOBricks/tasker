#!/usr/bin/env bash
set -euo pipefail

# One-command Tailscale Funnel setup for Tasker on the OCI ARM64 VM.
# Replaces sslip.io (which can be blocked by university DNS filters) with https://tasker.<tailnet>.ts.net
# Usage: sudo bash deploy/tailscale-funnel-setup.sh

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run with sudo: sudo bash $0"
  exit 1
fi

if ! command -v tailscale >/dev/null 2>&1; then
  curl -fsSL https://tailscale.com/install.sh | sh
fi

if ! tailscale status >/dev/null 2>&1; then
  echo "==> Connecting Tailscale (open the login URL if prompted)..."
  tailscale up --hostname=tasker
fi

# Serve Flutter Web directly from PocketBase (:8090) alongside /api, /_/, and /give
ln -sfn /opt/tasker/web /opt/tasker/pb_public
systemctl restart tasker

# Expose :8090 over public HTTPS via Tailscale Funnel
tailscale funnel --bg 8090

TS_DNS="$(tailscale status --json | sed -n 's/.*"DNSName": "\([^"]*\)".*/\1/p' | head -1 | sed 's/\.$//')"
if [[ -n "${TS_DNS}" && -f /opt/tasker/.env ]]; then
  TS_URL="https://${TS_DNS}"
  sed -i "s|^TASKER_DOMAIN=.*|TASKER_DOMAIN=${TS_DNS}|" /opt/tasker/.env
  sed -i "s|^TASKER_PUBLIC_URL=.*|TASKER_PUBLIC_URL=${TS_URL}|" /opt/tasker/.env
  systemctl restart tasker
  echo ""
  echo "=========================================================="
  echo " Tailscale Funnel active: ${TS_URL}"
  echo " Next (one-time):"
  echo "  1. Add OAuth callbacks:"
  echo "     - ${TS_URL}/api/oauth2-redirect"
  echo "     - ${TS_URL}/api/integrations/google/callback"
  echo "     - ${TS_URL}/api/integrations/microsoft/callback"
  echo "  2. Update GitHub Actions variable TASKER_API_URL=${TS_URL}"
  echo "=========================================================="
else
  tailscale funnel status
fi
