#!/usr/bin/env bash
# Writes this node's Tailscale IPv4 into the .env files that need it (TAILSCALE_IP=).
# Run after `tailscale up` on a new box, and again if the node's IP changes.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ip="$(tailscale ip -4 | head -1)"
if [ -z "$ip" ]; then
  echo "error: tailscale ip -4 returned nothing, is tailscale up?" >&2
  exit 1
fi

for f in caddy/.env mc-survival/.env; do
  path="$repo/$f"
  if [ ! -f "$path" ]; then
    echo "warn: $f missing, skipping (restore it from Bitwarden first)" >&2
    continue
  fi
  tmp="$(mktemp)"
  grep -v '^TAILSCALE_IP=' "$path" > "$tmp" || true
  if [ -s "$tmp" ] && [ -n "$(tail -c1 "$tmp")" ]; then echo >> "$tmp"; fi
  echo "TAILSCALE_IP=$ip" >> "$tmp"
  chmod 600 "$tmp"
  cat "$tmp" > "$path"
  chmod 600 "$path"
  rm -f "$tmp"
  echo "updated $f"
done
echo "TAILSCALE_IP=$ip"
