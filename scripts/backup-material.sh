
#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"

CATALOGUE_ONLY=false

# Parse arguments
for arg in "$@"; do
  case "$arg" in
    --catalogue-only)
      CATALOGUE_ONLY=true
      ;;
    --help|-h)
      echo "Usage:"
      echo "  bash scripts/backup-material.sh [--catalogue-only]"
      echo
      echo "Options:"
      echo "  --catalogue-only  Exclude historical outbox records"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 1
      ;;
  esac
done

load_database_config
load_minio_config

TIMESTAMP="$(date +'%Y-%m-%d_%H%M%S')"
BACKUP_DIR="$BACKUP_ROOT/$TIMESTAMP"

TEMP_DB_DUMP="/tmp/material-db.dump"

DUMP_OPTIONS=(-Fc)

if [[ "$CATALOGUE_ONLY" == true ]]; then
  BACKUP_MODE="catalogue-only"
  DUMP_OPTIONS+=(--exclude-table-data=public.outbox_event)
else
  BACKUP_MODE="full"
fi

cleanup() {
  docker compose exec -T "$DB_SERVICE" \
    rm -f "$TEMP_DB_DUMP" >/dev/null 2>&1 || true
}

trap cleanup EXIT

echo
echo "======================================"
echo " Material backup"
echo "======================================"
echo
echo "Backup mode: $BACKUP_MODE"
echo
echo "Environment configuration:"
echo "  Compose file: $COMPOSE_FILE"
echo "  Environment:  $COMPOSE_ENV_FILES"
echo
echo "Database configuration:"
echo "  Service:  $DB_SERVICE"
echo "  Database: $DB_NAME"
echo "  User:     $DB_USER"
echo
echo "MinIO bucket:"
echo "  $MINIO_BUCKET"
echo
echo "Creating backup:"
echo "  $BACKUP_DIR"
echo

if [[ "$CATALOGUE_ONLY" == true ]]; then
  echo "Historical outbox records will be excluded."
  echo "The source database will not be modified."
  echo
fi

mkdir -p "$BACKUP_ROOT"
mkdir "$BACKUP_DIR"
mkdir "$BACKUP_DIR/minio"

echo "Backing up PostgreSQL..."

docker compose exec -T "$DB_SERVICE" \
  pg_dump \
  -U "$DB_USER" \
  "${DUMP_OPTIONS[@]}" \
  -f "$TEMP_DB_DUMP" \
  "$DB_NAME"

echo
echo "Validating PostgreSQL dump..."

docker compose exec -T "$DB_SERVICE" \
  pg_restore \
  -l \
  "$TEMP_DB_DUMP" \
  >/dev/null

echo "PostgreSQL dump is valid."

echo
echo "Copying PostgreSQL dump to backup directory..."

docker compose cp \
  "$DB_SERVICE:$TEMP_DB_DUMP" \
  "$BACKUP_DIR/material-db.dump"

echo "PostgreSQL backup complete."

echo
echo "Backing up MinIO bucket:"
echo "  $MINIO_BUCKET"

mc mirror \
  "local/$MINIO_BUCKET" \
  "/backups/$TIMESTAMP/minio/$MINIO_BUCKET"

echo
echo "MinIO backup complete."

# Record the backup mode
printf '%s\n' "$BACKUP_MODE" > "$BACKUP_DIR/BACKUP_MODE"

touch "$BACKUP_DIR/BACKUP_COMPLETE"

echo
echo "======================================"
echo " Backup completed successfully"
echo "======================================"
echo
echo "Backup mode: $BACKUP_MODE"
echo
echo "Backup files:"

find "$BACKUP_DIR" -type f -print

echo
echo "Total backup size:"

du -sh "$BACKUP_DIR"

echo
echo "Backup location:"
echo "  $BACKUP_DIR"
echo
echo "Run verification before using this backup for restoration:"
echo "  bash scripts/verify-material-backup.sh \"$BACKUP_DIR\""
