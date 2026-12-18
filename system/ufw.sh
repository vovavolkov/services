#!/usr/bin/env bash
# Firewall rules for the server. Idempotent, run with sudo.
# Public: 80 and 443 (HTTP, HTTPS and HTTP/3). Everything else is reachable only over tailscale0. SSH is not open publicly.
# Run this after `tailscale up`, while connected over Tailscale, otherwise enabling the firewall can lock you out.
# Usage: sudo ./ufw.sh [--force]
#   --force  enable even if the current SSH session is not coming from Tailscale
set -euo pipefail

FORCE=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

# Client IP of the current SSH session, empty if there is none (console or unknown).
client_ip() {
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    echo "${SSH_CONNECTION%% *}"
    return
  fi
  if [[ -n "${SSH_CLIENT:-}" ]]; then
    echo "${SSH_CLIENT%% *}"
    return
  fi
  # sudo usually strips SSH_CONNECTION, fall back to the login record of this terminal.
  local from
  from="$(who -m 2>/dev/null | sed -n 's/.*(\(.*\)).*/\1/p')"
  echo "$from"
}

is_tailscale_ip() {
  local ip="$1" a b
  if [[ "$ip" == *:* ]]; then
    [[ "${ip,,}" == fd7a:115c:a1e0:* ]]
    return
  fi
  IFS=. read -r a b _ <<<"$ip"
  [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] && (( a == 100 && b >= 64 && b <= 127 ))
}

ip="$(client_ip)"
if [[ -z "$ip" && ! -t 0 ]] && (( FORCE == 0 )); then
  cat >&2 <<MSG
Refusing to enable ufw: cannot determine where this session comes from, and there is no terminal (for example `ssh host sudo ufw.sh`).
Run it from an interactive ssh session over Tailscale, or from the Hetzner console.
Pass --force to enable anyway.
MSG
  exit 1
fi
if [[ -n "$ip" ]] && ! is_tailscale_ip "$ip" && (( FORCE == 0 )); then
  cat >&2 <<MSG
Refusing to enable ufw: this SSH session comes from $ip, which is not a Tailscale address.
SSH is not open publicly, so enabling the firewall would cut this session off and lock you out.
Reconnect over Tailscale and run this again, or use the Hetzner web console.
Pass --force to enable anyway.
MSG
  exit 1
fi

ufw default deny incoming
ufw default allow outgoing
ufw allow 80
ufw allow 443
ufw allow in on tailscale0

ufw --force enable
ufw status verbose
