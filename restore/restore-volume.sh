#!/bin/bash
#
# Restore a Docker named volume from a backup made by backup/backup_volume.sh.
#
# Stops the container, moves the current volume contents into a
# before-restore-<timestamp> directory inside the volume (nothing is deleted),
# extracts the archive into the volume, then starts the container again.
# Delete the before-restore-* directory by hand once the restore is confirmed.
#
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/common.sh"

HELPER_IMAGE="${HELPER_IMAGE:-alpine}"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [-y] [--dry-run] <container> <volume> <name> [date|file|path]

  Restores a Docker volume from a <name>_*.tar.gz backup.
  Accepts a full path, a filename, or just the date (e.g. 20261101).
  Defaults to the newest backup.

  Example: $(basename "$0") mealie mealie_mealie-data mealie

  --dry-run   verify the backup and show what would happen, change nothing
  -y, --yes   skip the confirmation prompt (for unattended use)

$(if (( ${#NAME_HINT} )); then list_archives "$NAME_HINT"; else printf "Available in %s:\n" "$BACKUP_DIR"; ls -1t "$BACKUP_DIR"/*_[0-9]*.tar.gz 2>/dev/null | sed "s/^/  /" || echo "  (none)"; fi)
USAGE
}

NAME_HINT=""
DRY_RUN=0
FILTERED=()
for a in "$@"; do
    case "$a" in
        --dry-run) DRY_RUN=1 ;;
        *) FILTERED+=("$a") ;;
    esac
done
# Show the matching backups in the usage message when a name was given
(( ${#FILTERED[@]} >= 3 )) && NAME_HINT="${FILTERED[2]}"
parse_flags ${FILTERED[@]+"${FILTERED[@]}"}
(( ${#ARGS[@]} >= 3 && ${#ARGS[@]} <= 4 )) || { usage; exit 1; }
need_cmd docker; need_cmd sha256sum

CONTAINER="${ARGS[0]}"; VOLUME="${ARGS[1]}"; NAME="${ARGS[2]}"

if (( ${#ARGS[@]} == 4 )); then
    ARCHIVE="$(resolve_archive "${ARGS[3]}" "$NAME")"
else
    ARCHIVE="$(ls -1r "$BACKUP_DIR/${NAME}_"*.tar.gz 2>/dev/null | head -n 1 || true)"
    [[ -n "$ARCHIVE" ]] || die "no ${NAME}_*.tar.gz found in $BACKUP_DIR"
fi
ARCHIVE="$(readlink -f "$ARCHIVE")"

docker volume inspect "$VOLUME" >/dev/null 2>&1 || die "volume '$VOLUME' not found"
docker inspect "$CONTAINER" >/dev/null 2>&1 || die "container '$CONTAINER' not found"

# === VERIFY ===
verify_archive "$ARCHIVE"
tar -tzf "$ARCHIVE" >/dev/null || die "$ARCHIVE is corrupt or truncated"
info "Archive lists $(tar -tzf "$ARCHIVE" | wc -l) entries"

STAMP="$(date +%Y%m%d-%H%M%S)"
ASIDE="before-restore-$STAMP"

if (( DRY_RUN )); then
    info "Dry run: would restore $ARCHIVE"
    info "Dry run: would stop container $CONTAINER"
    info "Dry run: would move current contents of volume $VOLUME into $ASIDE inside the volume"
    info "Dry run: would extract the archive into volume $VOLUME"
    info "Dry run: would start $CONTAINER and wait for it to be running/healthy"
    info "Dry run: current volume top level:"
    docker run --rm -v "$VOLUME":/data:ro "$HELPER_IMAGE" ls -1 /data | sed 's/^/    /'
    exit 0
fi

confirm "This will replace the contents of volume $VOLUME with $(basename "$ARCHIVE"). The old contents are kept in $ASIDE inside the volume."

STOPPED=0
trap 'if (( STOPPED )); then docker start "$CONTAINER" >/dev/null 2>&1 || true; fi' EXIT

info "Stopping $CONTAINER"
docker stop "$CONTAINER" >/dev/null
STOPPED=1

info "Moving current contents aside to $ASIDE"
docker run --rm -v "$VOLUME":/data "$HELPER_IMAGE" sh -c \
    "mkdir -p /data/$ASIDE && for f in /data/* /data/.[!.]* /data/..?*; do [ -e \"\$f\" ] || continue; case \"\$f\" in /data/before-restore-*) continue ;; esac; mv \"\$f\" /data/$ASIDE/; done"

info "Extracting $(basename "$ARCHIVE")"
docker run --rm -v "$VOLUME":/data -v "$(dirname "$ARCHIVE")":/in:ro "$HELPER_IMAGE" \
    tar xzf "/in/$(basename "$ARCHIVE")" -C /data

info "Starting $CONTAINER"
docker start "$CONTAINER" >/dev/null
STOPPED=0

waited=0
while (( waited < 120 )); do
    status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$CONTAINER")"
    [[ "$status" == "healthy" || "$status" == "running" ]] && break
    sleep 3; waited=$((waited + 3))
done
[[ "$status" == "healthy" || "$status" == "running" ]] || die "$CONTAINER is $status, check: docker logs $CONTAINER"

cat <<DONE

Restore complete.

  $CONTAINER is $status. Open the web UI and check the data is as expected.
  The previous contents are in volume $VOLUME under /$ASIDE. Remove them when
  happy: docker run --rm -v $VOLUME:/data alpine rm -rf /data/$ASIDE
DONE
