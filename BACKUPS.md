# Backups

Overview of the whole backup routine. Restore procedures are in [RESTORE.md](RESTORE.md) and the scripts in [`restore/`](restore/).

## What is backed up

| What | Produced by | Output in `~/backups` (server) |
|---|---|---|
| Syncthing `org`, `life` and `claude` (the Mac's `~/.claude`: Claude Code conversations, memory and settings) folders, stored encrypted (`/home/vova/Syncthing/org`, `/home/vova/Syncthing/life`, `/home/vova/Syncthing/claude`) | `backup/backup.sh` | `org-enc_YYYYMMDD.tar.gz`, `life-enc_YYYYMMDD.tar.gz`, `claude-enc_YYYYMMDD.tar.gz` + `.checksum` |
| Paperless-ngx | `backup/paperlessbackup.sh` (runs `document_exporter`, then `backup.sh` on the export dir) | `paperless_YYYYMMDD.tar.gz`, `paperless.checksum` |
| Firefly III (MariaDB dump + uploads) | `backup/backup_firefly_docker.sh` | `fireflyiii_YYYYMMDD.tar.gz` + `.sha256` |
| AdGuard Home settings (`AdGuardHome.yaml` from the `adguardhome_config` volume; query logs and stats in the work volume are not backed up) | `backup/backup_adguard.sh` | `adguard_YYYYMMDD.yaml` + `.sha256` (mode 600, contains the admin password hash) |
| Mealie (recipes, SQLite database and images from the `mealie_mealie-data` volume) | `backup/backup_volume.sh` | `mealie_YYYYMMDD.tar.gz` + `.sha256`, `mealie.checksum` |
| Readeck (SQLite database and config from the `readeck_readeck-data` volume) | `backup/backup_volume.sh` | `readeck_YYYYMMDD.tar.gz` + `.sha256`, `readeck.checksum` |
| Minecraft survival world | `mc-backup` side-car in `mc-survival/docker-compose.yaml` (not cron) | `mc-survival/mc-survival-YYYYMMDD-HHMMSS/` (rsync directories), daily 04:00, newest 5 kept. The stack is archived and not running, so no snapshots are being made (the side-car only runs with the stack) |

Archived Minecraft world: the world played with my girlfriend (vanilla, then Fabric 1.21.8; last played 24 Jan 2026) is kept permanently as `~/backups/archive/mc-gf-world-20260124.tar.gz` (+ `.sha256`). It is a ready-to-run package: `docker-compose.yaml` (itzg/minecraft-server pinned to the original Minecraft, Fabric and mod versions), a `README.md`, and `data/` (world, config, server.properties, whitelist). A verified copy is in `~/backups/vovaserver/archive/` on the Mac. `archive/` is never rotated by any script. Restore: extract anywhere with Docker and run `docker compose up -d`.

## Schedule (server, user `vova`)

Exact copy in [`backup/crontab.txt`](backup/crontab.txt):

```
0 3 1 * * /home/vova/services/backup/paperlessbackup.sh
0 4 1 * * /home/vova/services/backup/backup_firefly_docker.sh
30 3 1 * * /home/vova/services/backup/backup_adguard.sh
10 3 * * 0 /home/vova/services/backup/backup.sh /home/vova/Syncthing/org org-enc > /dev/null 2>&1
20 3 * * 0 /home/vova/services/backup/backup.sh /home/vova/Syncthing/life life-enc > /dev/null 2>&1
30 3 * * 0 /home/vova/services/backup/backup.sh /home/vova/Syncthing/claude claude-enc > /dev/null 2>&1
45 3 1 * * /home/vova/services/backup/backup_volume.sh mealie mealie_mealie-data mealie
50 3 1 * * /home/vova/services/backup/backup_volume.sh readeck readeck_readeck-data readeck
```

- Paperless: 1st of the month, 03:00
- Firefly III: 1st of the month, 04:00
- AdGuard Home: 1st of the month, 03:30
- org-enc, life-enc, claude-enc: Sundays 03:10, 03:20 and 03:30
- Mealie: 1st of the month, 03:45
- Readeck: 1st of the month, 03:50

The crontab itself is not read from git. After editing `backup/crontab.txt`, install it with `crontab` (note it contains only the job lines, no comment header).

## Syncthing `uni` folder

Not backed up with tarballs. The server copy is a receive-only Syncthing folder (`uni`) with staggered file versioning (90 days, `~/Syncthing/uni/.stversions`), and the live copy is on the Mac. To restore a file, copy it from `.stversions` on the server (the file name has a `~YYYYMMDD-HHMMSS` suffix) back into the Mac's `~/uni`. Pause the folder in Syncthing first if restoring many files, otherwise Syncthing propagates the restored files to every peer as soon as they land.

## Where tarballs go and how they rotate

All on the server in `/home/vova/backups`. Retention is 1 of every backup on the server, which is a staging area for the Mac pull. The Mac keeps 2 (see below).

- `backup.sh <source_path> <name>`: computes an md5 over all files in the source; if it matches `<name>.checksum` the backup is skipped ("No changes detected"). Otherwise it writes `<name>_YYYYMMDD.tar.gz`, updates the checksum file and keeps the newest tarball (`MAX_BACKUPS=1`). The checksum file is a hash of the source tree, not of the archive.
- `paperlessbackup.sh`: exports into `/opt/docker/paperless-ngx/export` with `document_exporter -d` (snapshot, deleted docs removed), then calls `backup.sh` on that directory with name `paperless`. Newest 1 kept; skipped if nothing changed.
- `backup_firefly_docker.sh`: dumps MariaDB (`firefly_iii_db`) and copies uploads from `firefly_iii_core`, tars them, verifies the archive (non-empty dump, tables `users`, `accounts`, `transactions`, uploads dir), writes a real `.sha256` of the archive and keeps the newest 1 (`MAX_BACKUPS`).
- `backup_adguard.sh`: copies `AdGuardHome.yaml` out of `adguardhome-adguardhome-1` with `docker cp`, checks it is non-empty and has the top-level keys `dns:`, `filters:` and `users:`, writes a `.sha256`, and keeps the newest 1 (`MAX_BACKUPS`). If the config is identical (same sha256) to the newest existing backup, nothing new is written. Restore: `restore/restore-adguard.sh` (see RESTORE.md).
- `backup_volume.sh <container> <volume> <name>`: generic backup of a Docker named volume. It stops the container, hashes the volume contents (log files excluded) and skips if the hash matches `<name>.checksum`, otherwise tars the volume through a throwaway alpine container, restarts the container (a trap guarantees this even on error), verifies the archive with `tar -tzf`, writes a real `.sha256` and keeps the newest 1 (`MAX_BACKUPS`). The container is down for a few seconds. Restore: `restore/restore-volume.sh` (see RESTORE.md).
- Credentials: the Firefly script reads `MYSQL_*` from `fireflyiii/.db.env` (not committed). No secrets are hardcoded in any script.
- Paths are overridable by environment variable (`BACKUP_DIR`, `FIREFLY_DIR`, `ADGUARD_CONTAINER`, `HELPER_IMAGE`, `PAPERLESS_DIR`, `EXPORT_DIR`, `BACKUP_SCRIPT`).

## Mac pull (off-site copy)

`/Users/vova/backups/copyBackups.sh` on the Mac, run by a launchd LaunchAgent (label `com.vova.copybackups`):

```
~/Library/LaunchAgents/com.vova.copybackups.plist
StartCalendarInterval: Monday 05:00
ProgramArguments: /bin/bash /Users/vova/backups/copyBackups.sh
launchctl kickstart gui/$(id -u)/com.vova.copybackups   # run by hand
```

Mondays 05:00. Output is appended to `~/backups/copyBackups.log` on each run. After editing the plist, reload it with `launchctl bootout gui/$(id -u)/com.vova.copybackups` then `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.vova.copybackups.plist`. The script is generic. It connects by ssh to `vovaserver` as `vova` and rsyncs `/home/vova/backups/` into `~/backups/vovaserver/` on the Mac (no `--delete`). It skips `*.checksum` (source-tree hashes, only meaningful on the server), `mc-survival/` (the stack is archived, so it is no longer pulled) and temp files. `archive/` is included and never pruned. Then it prunes the top level of `~/backups/vovaserver/`: files are grouped by the name before `_YYYYMMDD`, the newest 2 dates per name are kept and older ones are deleted, `.sha256` files included. Finally it verifies every `.sha256`. New services need no script change. The Mac copy includes the encrypted `org-enc`, `life-enc` and `claude-enc` tarballs.

The script and the plist are Mac-only and are not in this repo. If the Mac is asleep at 05:00, launchd runs the job when the Mac wakes. If the Mac is powered off, that week's run is skipped. The Mac must be able to reach `vovaserver` when it runs.

The Minecraft side-car prunes to the newest 5 daily backups on the server, but the stack is archived and nothing is pulled to the Mac. The archived world is kept separately in `archive/`.

## Webhook

The `webhook` service (hooks that start and stop Minecraft stacks and publish to MQTT) is documented in [webhook/README.md](webhook/README.md). The repo holds a copy of its hooks, scripts and unit file; the live files are in `/etc/webhook`, `/var/scripts` and `/etc/systemd/system`.

## Configs

- Stack configuration (compose files, restore and backup scripts, docs) is this git repo, remote `git@github.com:vovavolkov/services.git`.
- Secrets live in `*.env` files next to each compose file and are gitignored. Keep a copy of them outside the server (see RESTORE.md, Firefly `APP_KEY`).
- Runtime data (`mc-survival/.data/`, `pingvin/data/`) is gitignored and covered only by the backups above where listed.

## Restore

## Encrypted folders (org, life, claude)

`~/org`, `~/life` and `~/.claude` on the Mac are shared with this server as Syncthing untrusted devices: the server holds only encrypted file names and contents (`*.syncthing-enc`) and never sees the password. The weekly tarballs therefore contain encrypted data. The folder password is in Bitwarden. The Mac pull also copies the encrypted tarballs.

See [RESTORE.md](RESTORE.md) and the per-service scripts in [`restore/`](restore/) (`restore-firefly.sh`, `restore-adguard.sh`, `restore-volume.sh`, `restore-paperless.sh`, `restore-minecraft.sh`).

## Pushing from the server

The server pushes directly with a deploy key: `~/.ssh/services_deploy` (ed25519), added to the GitHub repo under Settings > Deploy keys with write access. The repo uses it via `git config core.sshCommand "ssh -i ~/.ssh/services_deploy -o IdentitiesOnly=yes"`, so plain `git push` / `git pull` work on the server. The key only has access to this repo.

## Updating stacks

In each stack directory:

```
docker compose pull && docker compose up -d
```
