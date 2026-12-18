#!/usr/bin/env bash
# One-off cleanup after the 26.04 upgrade, delete after running.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

step() { printf '\n==> %s\n' "$*"; }

step "Old caddy service (Caddy runs in docker now)"
if systemctl list-unit-files caddy.service >/dev/null 2>&1 && systemctl cat caddy.service >/dev/null 2>&1; then
  systemctl disable --now caddy.service || true
fi
rm -fv /etc/systemd/system/caddy.service

step "Old syncthing unit override"
rm -fv /etc/systemd/system/syncthing@.service
systemctl daemon-reload
systemctl restart syncthing@vova || echo "warning: syncthing restart failed"

step "Purge unused packages"
to_purge=()
for p in nginx nginx-common certbot python3-certbot-nginx caddy; do
  if dpkg -s "$p" >/dev/null 2>&1; then
    to_purge+=("$p")
  fi
done
if ((${#to_purge[@]})); then
  apt-get purge -y "${to_purge[@]}"
else
  echo "nothing to purge"
fi

step "Old keyrings and apt sources"
rm -fv /usr/share/keyrings/caddy-stable-archive-keyring.gpg \
       /usr/share/keyrings/nodesource.gpg \
       /etc/apt/sources.list.d/nodesource.sources \
       /etc/apt/sources.list.d/third-party.sources \
       /etc/apt/sources.list.d/syncthing.list.disabled \
       /etc/apt/sources.list.d/*.distUpgrade

step "Autoremove"
apt-get autoremove --purge -y

step "Old stack directories"
rm -rf /home/vova/stack /home/vova/stack.c

step "ufw status"
ufw status verbose || true

step "Failed units"
systemctl --no-pager --failed || true
