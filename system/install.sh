#!/usr/bin/env bash
# Rebuild or repair the server base system from this repo. Idempotent, run with sudo.
set -euo pipefail

ADMIN_USER="${ADMIN_USER:-vova}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

PACKAGES=(
  docker-ce docker-ce-cli containerd.io docker-compose-plugin docker-buildx-plugin
  tailscale syncthing mosquitto mosquitto-clients webhook ufw git rsync jq curl
)

step() { printf '\n==> %s\n' "$*"; }

fetch_key() { # url dest [dearmor]
  local url="$1" dest="$2" dearmor="${3:-}"
  if [[ -s "$dest" ]]; then
    echo "have $dest"
    return
  fi
  local tmp
  tmp="$(mktemp)"
  curl -fsSL "$url" -o "$tmp"
  if [[ -n "$dearmor" ]] && grep -q 'BEGIN PGP' "$tmp"; then
    gpg --dearmor --yes -o "$dest" "$tmp"
  else
    install -m 0644 "$tmp" "$dest"
  fi
  rm -f "$tmp"
  chmod 0644 "$dest"
  echo "fetched $dest"
}

step "Prerequisites"
apt-get update
apt-get install -y ca-certificates curl gnupg

step "Apt keyrings"
install -d -m 0755 /etc/apt/keyrings
fetch_key https://download.docker.com/linux/ubuntu/gpg /etc/apt/keyrings/docker.asc
fetch_key https://pkgs.tailscale.com/stable/ubuntu/resolute.noarmor.gpg /etc/apt/keyrings/tailscale-archive-keyring.gpg
fetch_key https://syncthing.net/release-key.gpg /etc/apt/keyrings/syncthing-archive-keyring.gpg dearmor

step "Apt sources"
for f in docker tailscale syncthing; do
  install -m 0644 "$SCRIPT_DIR/apt/$f.sources" "/etc/apt/sources.list.d/$f.sources"
done

step "Remove obsolete apt sources"
rm -fv /etc/apt/sources.list.d/nodesource.sources \
       /etc/apt/sources.list.d/third-party.sources \
       /etc/apt/sources.list.d/syncthing.list.disabled \
       /etc/apt/sources.list.d/*.distUpgrade \
       /etc/apt/sources.list.d/*.list.save

step "apt-get update"
apt-get update

step "Install packages"
# Also upgrades already installed packages, which moves the old jammy docker builds to the resolute ones.
apt-get install -y "${PACKAGES[@]}"

step "sysctl (Tailscale exit node forwarding)"
install -m 0644 "$SCRIPT_DIR/sysctl/99-tailscale.conf" /etc/sysctl.d/99-tailscale.conf

step "sshd drop-in (key-only login)"
install -d -m 0755 /etc/ssh/sshd_config.d
install -m 0644 "$SCRIPT_DIR/ssh/10-local.conf" /etc/ssh/sshd_config.d/10-local.conf
if sshd -t; then
  systemctl reload ssh
else
  echo "sshd -t failed, removing the drop-in and not reloading" >&2
  rm -f /etc/ssh/sshd_config.d/10-local.conf
  exit 1
fi

step "Mosquitto"
install -d -m 0755 /etc/mosquitto/conf.d /etc/systemd/system/mosquitto.service.d
install -m 0644 "$SCRIPT_DIR/mosquitto/tailnet.conf" /etc/mosquitto/conf.d/tailnet.conf
install -m 0644 "$SCRIPT_DIR/mosquitto/override.conf" /etc/systemd/system/mosquitto.service.d/override.conf

step "Webhook"
WEBHOOK_SRC="$REPO_DIR/webhook"
if ! id webhook >/dev/null 2>&1; then
  useradd --system --home-dir /var/webhook --shell /usr/sbin/nologin webhook
fi
install -d -m 0755 -o webhook -g webhook /var/webhook
install -d -m 0755 -o root -g root /etc/webhook /var/scripts
install -m 0644 -o webhook -g webhook "$WEBHOOK_SRC/hooks.json" /etc/webhook/hooks.json
for s in "$WEBHOOK_SRC"/scripts/*.sh; do
  install -m 0755 -o root -g root "$s" "/var/scripts/$(basename "$s")"
done
install -m 0644 -o root -g root "$WEBHOOK_SRC/webhook.service" /etc/systemd/system/webhook.service

step "Docker group for $ADMIN_USER"
usermod -aG docker "$ADMIN_USER"

step "Reload and enable services"
systemctl daemon-reload
sysctl --system >/dev/null
systemctl enable --now docker tailscaled "syncthing@${ADMIN_USER}"
systemctl enable mosquitto webhook
systemctl restart mosquitto webhook

step "Status"
systemctl --no-pager --failed || true

cat <<MSG

==> Manual steps still to do on a fresh server
 1. sudo tailscale up --advertise-exit-node, then approve the exit node and set the IP to 100.79.21.111 in the admin console (Machines > this node > Edit IP address)
 2. Restore .env files from Bitwarden into ${REPO_DIR}:
      caddy/.env
      fireflyiii/.env
      fireflyiii/.db.env
      fireflyiii/.importer.env
      paperless-ngx/.env
      paperless-ngx/docker-compose.env
      mc-survival/.env
 3. Run ${SCRIPT_DIR}/set-tailscale-ip.sh as vova (needs tailscale up first)
 4. Start each stack: cd <stack> && docker compose up -d
 5. Restore data with ${REPO_DIR}/restore/*.sh
 6. Install the crontab: crontab ${REPO_DIR}/backup/crontab.txt
 7. Pair Syncthing with the Mac (web UI, add the Mac device and shared folders org, life and claude, folder passwords for all three are in Bitwarden)
 8. Connect over Tailscale, then run: sudo ${SCRIPT_DIR}/ufw.sh
 9. Run the Mac pull once to confirm backups flow again
MSG
