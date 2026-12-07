#!/usr/bin/env bash
set -Eeuo pipefail

# Run from backend/ (or set BACKUP_DIR explicitly). The dump is written on
# the host; PostgreSQL credentials remain inside the Compose container.
BACKUP_DIR="${BACKUP_DIR:-./backups}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
OUTPUT="$BACKUP_DIR/smartshop-$STAMP.dump"
TMP="$OUTPUT.tmp"

cleanup() { rm -f "$TMP"; }
trap cleanup EXIT

docker compose exec -T db pg_dump -U shop -d smartshop -Fc > "$TMP"
test -s "$TMP"
docker compose exec -T db pg_restore --list < "$TMP" >/dev/null
mv "$TMP" "$OUTPUT"
chmod 600 "$OUTPUT"
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
chmod 600 "$OUTPUT.sha256"
printf 'Backup created and archive-verified: %s\n' "$OUTPUT"
printf 'Copy this file and its checksum off the host; a local-only backup is not disaster recovery.\n'
