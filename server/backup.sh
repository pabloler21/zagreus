#!/usr/bin/env bash
# Encrypted database dump, every 6 hours from cron:
#   0 */6 * * * /srv/zagreus/server/backup.sh
#
# Reads BACKUP_PASSPHRASE (required), BACKUP_DIR, BACKUP_KEEP_DAYS and
# BACKUP_UPLOAD_CMD from the environment or server/.env. Keep a copy of the
# passphrase away from the server: without it a backup cannot be read.
#
# Restore (the api stopped, so nothing writes meanwhile):
#   docker compose --env-file server/.env -f server/compose.yaml stop api
#   openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:BACKUP_PASSPHRASE \
#     -in zagreus-DATE.dump.enc |
#     docker compose --env-file server/.env -f server/compose.yaml exec -T db \
#       pg_restore -U zagreus -d zagreus --clean --if-exists --single-transaction
#   docker compose --env-file server/.env -f server/compose.yaml start api
set -euo pipefail

cd "$(dirname "$0")"
env_file="${ENV_FILE:-.env}"
# Only the backup settings, read as plain text: .env is not a shell script.
for name in BACKUP_PASSPHRASE BACKUP_DIR BACKUP_KEEP_DAYS BACKUP_UPLOAD_CMD; do
  if [ -z "${!name:-}" ] && [ -f "$env_file" ]; then
    value="$(sed -n "s/^$name=//p" "$env_file" | tail -n 1 | tr -d '\r')"
    export "$name=$value"
  fi
done
: "${BACKUP_PASSPHRASE:?set BACKUP_PASSPHRASE}"
dir="${BACKUP_DIR:-./backups}"
mkdir -p "$dir"
umask 077
file="$dir/zagreus-$(date -u +%Y%m%dT%H%M%SZ).dump.enc"
trap 'rm -f "$file.tmp"' EXIT

docker compose --env-file "$env_file" -f compose.yaml exec -T db \
  pg_dump -U zagreus -d zagreus -Fc |
  openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt \
    -pass env:BACKUP_PASSPHRASE -out "$file.tmp"
mv "$file.tmp" "$file"
find "$dir" -name 'zagreus-*.dump.enc' -mtime "+${BACKUP_KEEP_DAYS:-14}" -delete

# No storage service is contracted yet: set this to copy the file off the server.
if [ -n "${BACKUP_UPLOAD_CMD:-}" ]; then
  $BACKUP_UPLOAD_CMD "$file"
fi
echo "$file"
