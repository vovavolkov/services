#!/bin/bash
#
# Generic backup of a Docker named volume: briefly stops the container, tars
# the volume through a throwaway alpine container, restarts the container,
# verifies the archive, checksums it and keeps the newest MAX_BACKUPS.
#
# Used for SQLite-backed services (Mealie, Readeck) where the database file
# must not change while it is copied. The container is always restarted, even
# on error. Log files (*.log, *.log.N) are left out of the archive and the
# change check, since they change constantly and are not worth keeping.
#
# Skipped when the volume contents hash matches the stored <name>.checksum.
#
# Usage: backup_volume.sh <container> <volume> <name>
#
# Output:
#   <name>_YYYYMMDD.tar.gz
#   <name>_YYYYMMDD.tar.gz.sha256
#   <name>.checksum
#
set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-/home/vova/backups}"
MAX_BACKUPS="${MAX_BACKUPS:-1}"
HELPER_IMAGE="${HELPER_IMAGE:-alpine}"

CONTAINER="${1:-}"
VOLUME="${2:-}"
NAME="${3:-}"
if [[ -z "$CONTAINER" || -z "$VOLUME" || -z "$NAME" ]]; then
    echo "Usage: $0 <container> <volume> <name>" >&2
    exit 1
fi

DATE="$(date +%Y%m%d)"
BACKUP_FILE="${NAME}_${DATE}.tar.gz"
OUT="$BACKUP_DIR/$BACKUP_FILE"
CHECKSUM_FILE="$BACKUP_DIR/${NAME}.checksum"
UIDGID="$(id -u):$(id -g)"

mkdir -p "$BACKUP_DIR"
TMP_NAME=".${NAME}.$$.tmp"
STOPPED=0

# === ALWAYS RESTART THE CONTAINER, CLEAN UP TEMP FILE ===
cleanup() {
    rm -f -- "$BACKUP_DIR/$TMP_NAME"
    if (( STOPPED )); then
        echo "Starting $CONTAINER..."
        docker start "$CONTAINER" >/dev/null || echo "ERROR: failed to start $CONTAINER!" >&2
        STOPPED=0
    fi
}
trap cleanup EXIT

docker volume inspect "$VOLUME" >/dev/null 2>&1 || { echo "ERROR: volume '$VOLUME' not found" >&2; exit 1; }
docker inspect "$CONTAINER" >/dev/null 2>&1 || { echo "ERROR: container '$CONTAINER' not found" >&2; exit 1; }

# === STOP ===
echo "Stopping $CONTAINER..."
docker stop "$CONTAINER" >/dev/null
STOPPED=1

# === CHECK FOR CHANGES ===
CURRENT_CHECKSUM="$(docker run --rm -v "$VOLUME":/data:ro "$HELPER_IMAGE" sh -c \
    "cd /data && find . -type f ! -name '*.log' ! -name '*.log.[0-9]*' -exec sha256sum {} + | sort -k2 | sha256sum" \
    | awk '{print $1}')"
[[ ${#CURRENT_CHECKSUM} -eq 64 ]] || { echo "ERROR: could not hash volume $VOLUME" >&2; exit 1; }
PREVIOUS_CHECKSUM="$(cat "$CHECKSUM_FILE" 2>/dev/null || true)"

if [[ "$CURRENT_CHECKSUM" == "$PREVIOUS_CHECKSUM" ]]; then
    echo "No changes detected in volume '$VOLUME'. Backup skipped."
    exit 0
fi

# === CREATE ARCHIVE ===
echo "Archiving volume $VOLUME..."
docker run --rm -v "$VOLUME":/data:ro -v "$BACKUP_DIR":/out "$HELPER_IMAGE" sh -c \
    "tar czf /out/$TMP_NAME --exclude='*.log' --exclude='*.log.[0-9]*' -C /data . && chown $UIDGID /out/$TMP_NAME && chmod 640 /out/$TMP_NAME"

# === RESTART EARLY, THE REST DOES NOT NEED THE CONTAINER STOPPED ===
echo "Starting $CONTAINER..."
docker start "$CONTAINER" >/dev/null
STOPPED=0

# === VERIFY ===
tar -tzf "$BACKUP_DIR/$TMP_NAME" >/dev/null || { echo "ERROR: archive failed verification!" >&2; exit 1; }
mv -f "$BACKUP_DIR/$TMP_NAME" "$OUT"
( cd "$BACKUP_DIR" && sha256sum "$BACKUP_FILE" > "$BACKUP_FILE.sha256" )
echo "$CURRENT_CHECKSUM" > "$CHECKSUM_FILE"

# === ROTATE (keep newest $MAX_BACKUPS) ===
mapfile -t STALE < <(ls -1r "$BACKUP_DIR/${NAME}_"*.tar.gz 2>/dev/null | tail -n +$((MAX_BACKUPS + 1)))
if (( ${#STALE[@]} > 0 )); then
    for old in "${STALE[@]}"; do
        echo "Pruning old backup: $(basename "$old")"
        rm -f -- "$old" "$old.sha256"
    done
fi

echo "Backup completed successfully!"
echo "Backup file:   $OUT"
echo "Checksum file: $OUT.sha256"
echo "Retention:     newest $MAX_BACKUPS kept in $BACKUP_DIR"
