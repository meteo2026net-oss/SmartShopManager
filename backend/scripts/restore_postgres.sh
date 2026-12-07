#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "${CONFIRM_RESTORE:-}" != "YES" ]]; then
  echo "Refusing restore. Set CONFIRM_RESTORE=YES after reviewing the destructive operation." >&2
  exit 2
fi
if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo "Usage: CONFIRM_RESTORE=YES $0 path/to/verified-backup.dump" >&2
  exit 2
fi
ARCHIVE="$1"
if [[ ! -s "$ARCHIVE" ]]; then
  echo "Backup archive is empty." >&2
  exit 2
fi
if [[ -f "$ARCHIVE.sha256" ]]; then
  sha256sum --check "$ARCHIVE.sha256"
else
  echo "No adjacent checksum file found; verify this archive independently before continuing." >&2
  exit 2
fi

echo "WARNING: this replaces objects in the target smartshop database."
echo "Stop application writes and confirm you selected the intended environment."
docker compose exec -T db pg_restore --list < "$ARCHIVE" >/dev/null
docker compose exec -T db pg_restore --single-transaction --clean --if-exists --no-owner --no-privileges --exit-on-error -U shop -d smartshop < "$ARCHIVE"
echo "Restore command completed. Verify migrations, health, row counts, and critical workflows before reopening traffic."
