# system

Base system config for the server (Ubuntu on a Hetzner VPS). The live files are deployed from here, so edit here and re-run `sudo system/install.sh`.

## Files

- `install.sh`: idempotent setup. Adds apt keys and repos (Docker, Tailscale, Syncthing), installs packages, deploys the configs below and the webhook files from `../webhook`, enables services, then prints the manual steps.
- `cleanup-once.sh`: one-off cleanup after the 26.04 upgrade (old nginx, certbot, caddy, nodesource, stray units and dirs). Delete after running.
- `apt/*.sources`: deb822 repo definitions, signed by keys in `/etc/apt/keyrings/`.
- `mosquitto/tailnet.conf`: MQTT listeners on loopback and `tailscale0`, no IP hardcoded.
- `mosquitto/override.conf`: systemd drop-in so mosquitto starts after Tailscale and retries on failure.
- `sysctl/99-tailscale.conf`: IP forwarding for the exit node.
- `ssh/10-local.conf`: key-only SSH login.
- `ufw.sh`: idempotent firewall setup. Default deny incoming, allow outgoing, allow 80 and 443 publicly (443 covers HTTP/3 too), allow everything on `tailscale0`. SSH is not open publicly. Run it with sudo after `tailscale up`. It refuses to enable ufw when the SSH session does not come from a Tailscale address (100.64.0.0/10 or fd7a:115c:a1e0::/48) unless `--force` is passed, since that would lock you out. A console session (no SSH client IP, stdin is a terminal) is allowed. With no detectable client IP and no terminal (for example `ssh h sudo system/ufw.sh`) it refuses unless `--force`: run it from an interactive ssh session over Tailscale or from the Hetzner console.
- `set-tailscale-ip.sh`: writes `TAILSCALE_IP` from `tailscale ip -4` into `caddy/.env` and `mc-survival/.env`. Run as vova after `tailscale up`, and again if the IP changes.

## Rebuild order

1. Install a fresh Ubuntu and create the user `vova` with your SSH key.
2. Clone this repo to `/home/vova/services` (deploy key or https).
3. Run `sudo system/install.sh`.
4. Work through the manual steps it prints at the end: `tailscale up --advertise-exit-node`, then approve the exit node and set the IP to 100.79.21.111 in the admin console, restore `.env` files from Bitwarden, run `system/set-tailscale-ip.sh` as vova (needs `tailscale up` first, it writes `TAILSCALE_IP` into `caddy/.env` and `mc-survival/.env`), `docker compose up -d` per stack, `restore/*.sh`, crontab, Syncthing pairing (folders org, life and claude, their passwords are in Bitwarden), Mac pull.
5. Once Tailscale is up and you are connected over it, run `sudo system/ufw.sh` to enable the firewall.

## Not here on purpose

- Secrets and `.env` files live in Bitwarden.
- Service data lives in `~/backups` on the server and in the Mac pull. See `../BACKUPS.md` and `../RESTORE.md`.
- Tailscale ACLs, DNS settings and the node IP assignment live in the Tailscale admin console.
- Webhook files stay in `../webhook` and are copied from there by `install.sh`.
