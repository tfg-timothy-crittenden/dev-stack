
#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-integrity.sh"

BACKUP_DIR=""
KEEP=false

TEMP_DB_DUMP="/tmp/material-db-verify.dump"

# Parse arguments
for arg in "$@"; do
  case "$arg" in
    --keep)
      KEEP=true
      ;;
    *)
      if [[ -z "$BACKUP_DIR" ]]; then
        BACKUP_DIR="$arg"
      else
        echo "Unknown argument: $arg"
        exit 1
      fi
      ;;
  esac
done

if [[ -z "$BACKUP_DIR" ]]; then
  echo "Usage:"
  echo "  ./scripts/verify-material-backup.sh backups/material/<timestamp> [--keep]"
  exit 1
fi

if [[ ! -d "$BACKUP_DIR" ]]; then
  echo "Backup directory does not exist:"
  echo "  $BACKUP_DIR"
  exit 1
fi

# Resolve absolute paths
BACKUP_ROOT="$(cd "$BACKUP_ROOT" && pwd -P)"
BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd -P)"

# Ensure the backup is inside the mounted backup root
case "$BACKUP_DIR" in
  "$BACKUP_ROOT"/*)
    BACKUP_RELATIVE_PATH="${BACKUP_DIR#"$BACKUP_ROOT"/}"
    ;;
  *)
    echo "ERROR: Backup must be inside BACKUP_ROOT."
    echo "  Backup: $BACKUP_DIR"
    echo "  Root:   $BACKUP_ROOT"
    exit 1
    ;;
esac

if [[ ! -f "$BACKUP_DIR/BACKUP_COMPLETE" ]]; then
  echo "ERROR: Backup is incomplete or was interrupted."
  echo "Missing:"
  echo "  $BACKUP_DIR/BACKUP_COMPLETE"
  exit 1
fi

# Invalidate any previous verification marker
rm -f "$BACKUP_DIR/BACKUP_VERIFIED"

# Determine backup mode
# Older backups without metadata are treated as full backups
if [[ -f "$BACKUP_DIR/BACKUP_MODE" ]]; then
  BACKUP_MODE="$(cat "$BACKUP_DIR/BACKUP_MODE")"
else
  BACKUP_MODE="full"
fi

case "$BACKUP_MODE" in
  full|catalogue-only)
    ;;
  *)
    echo "ERROR: Unknown backup mode: $BACKUP_MODE" >&2
    exit 1
    ;;
esac

SOURCE_DB_DUMP="$BACKUP_DIR/material-db.dump"

if [[ ! -f "$SOURCE_DB_DUMP" ]]; then
  echo "Database dump not found:"
  echo "  $SOURCE_DB_DUMP"
  exit 1
fi

# Load shared environment configuration
load_database_config
load_minio_config

MINIO_SOURCE_BUCKET="$MINIO_BUCKET"
MINIO_RESTORE_BUCKET="${MINIO_SOURCE_BUCKET}-restore-test"

RESTORE_DB="${DB_NAME}_restore_test"

if [[ ! -d "$BACKUP_DIR/minio/$MINIO_SOURCE_BUCKET" ]]; then
  echo "MinIO backup not found:"
  echo "  $BACKUP_DIR/minio/$MINIO_SOURCE_BUCKET"
  exit 1
fi

# Validate temporary restore targets
if [[ "$RESTORE_DB" == "$DB_NAME" ]]; then
  echo "ERROR: Live and restore databases must be different."
  exit 1
fi

if [[ "$(printf '%s' "$RESTORE_DB" | wc -c)" -gt 63 ]]; then
  echo "ERROR: Temporary database name exceeds PostgreSQL's identifier limit."
  exit 1
fi

if [[ "$MINIO_SOURCE_BUCKET" == "$MINIO_RESTORE_BUCKET" ]]; then
  echo "ERROR: Source and restore buckets must be different."
  exit 1
fi

if [[ "${#MINIO_RESTORE_BUCKET}" -gt 63 ]]; then
  echo "ERROR: Temporary MinIO bucket name exceeds the identifier limit."
  exit 1
fi

cleanup_temp_dump() {
  docker compose exec -T "$DB_SERVICE" \
    rm -f "$TEMP_DB_DUMP" >/dev/null 2>&1 || true
}

trap cleanup_temp_dump EXIT

# Execute a query against the temporary restored database
restore_query() {
  docker compose exec -T "$DB_SERVICE" \
    psql \
    -X \
    -A \
    -t \
    -v ON_ERROR_STOP=1 \
    -U "$DB_USER" \
    -d "$RESTORE_DB" \
    -c "$1"
}

echo
echo "======================================"
echo " Material backup verification"
echo "======================================"
echo
echo "Backup mode: $BACKUP_MODE"
echo
echo "Environment configuration:"
echo "  Compose file: $COMPOSE_FILE"
echo "  Environment:  $COMPOSE_ENV_FILES"
echo
echo "Backup:"
echo "  $BACKUP_DIR"
echo
echo "Database configuration:"
echo "  Service:            $DB_SERVICE"
echo "  Live database:      $DB_NAME"
echo "  User:               $DB_USER"
echo "  Temporary database: $RESTORE_DB"
echo
echo "MinIO configuration:"
echo "  Live bucket:        $MINIO_SOURCE_BUCKET"
echo "  Temporary bucket:   $MINIO_RESTORE_BUCKET"
echo
echo "Live data will NOT be modified."
echo

echo "Copying PostgreSQL dump into container..."

docker compose cp \
  "$SOURCE_DB_DUMP" \
  "$DB_SERVICE:$TEMP_DB_DUMP"

echo
echo "Validating PostgreSQL archive..."

docker compose exec -T "$DB_SERVICE" \
  pg_restore \
  -l \
  "$TEMP_DB_DUMP" \
  >/dev/null

echo "PostgreSQL archive is valid."

echo
echo "Removing previous temporary restore database..."

docker compose exec -T "$DB_SERVICE" \
  dropdb \
  -U "$DB_USER" \
  --if-exists \
  --force \
  "$RESTORE_DB"

echo
echo "Creating temporary restore database:"
echo "  $RESTORE_DB"

docker compose exec -T "$DB_SERVICE" \
  createdb \
  -U "$DB_USER" \
  "$RESTORE_DB"

echo
echo "Restoring PostgreSQL backup..."

docker compose exec -T "$DB_SERVICE" \
  pg_restore \
  --exit-on-error \
  --no-owner \
  --no-privileges \
  -U "$DB_USER" \
  -d "$RESTORE_DB" \
  "$TEMP_DB_DUMP"

echo
echo "Database restore complete."

echo
echo "Verifying restored database contents..."

MATERIAL_COUNT="$(restore_query \
  "SELECT COUNT(*) FROM public.material;")"

ASSET_COUNT="$(restore_query \
  "SELECT COUNT(*) FROM public.material_asset;")"

NODE_COUNT="$(restore_query \
  "SELECT COUNT(*) FROM public.material_node;")"

OUTBOX_COUNT="$(restore_query \
  "SELECT COUNT(*) FROM public.outbox_event;")"

echo
echo "Restored database contents:"
echo "  Materials:       $MATERIAL_COUNT"
echo "  Material nodes:  $NODE_COUNT"
echo "  Material assets: $ASSET_COUNT"
echo "  Outbox events:   $OUTBOX_COUNT"

# Catalogue-only backups must not contain historical outbox events
if [[ "$BACKUP_MODE" == "catalogue-only" ]]; then
  if [[ "$OUTBOX_COUNT" != "0" ]]; then
    echo
    echo "ERROR: Catalogue-only backup contains outbox events." >&2
    echo "  Expected: 0" >&2
    echo "  Actual:   $OUTBOX_COUNT" >&2
    exit 1
  fi

  echo
  echo "Catalogue-only outbox verification passed."
fi

echo
echo "Tables in restored database:"

docker compose exec -T "$DB_SERVICE" \
  psql \
  -U "$DB_USER" \
  -d "$RESTORE_DB" \
  -c '\dt'

echo
echo "Removing previous temporary MinIO bucket..."

mc rb \
  --force \
  "local/$MINIO_RESTORE_BUCKET" \
  2>/dev/null || true

echo
echo "Creating temporary MinIO bucket:"
echo "  $MINIO_RESTORE_BUCKET"

mc mb "local/$MINIO_RESTORE_BUCKET"

echo
echo "Restoring MinIO objects..."

mc mirror \
  "/backups/$BACKUP_RELATIVE_PATH/minio/$MINIO_SOURCE_BUCKET" \
  "local/$MINIO_RESTORE_BUCKET"

echo
echo "Restored MinIO objects:"

mc ls \
  --recursive \
  "local/$MINIO_RESTORE_BUCKET"

# Verify database-to-MinIO asset consistency
verify_asset_integrity "$RESTORE_DB" "$MINIO_RESTORE_BUCKET"

if [[ "$KEEP" == true ]]; then
  echo
  echo "Temporary restore targets kept:"
  echo "  Database:     $RESTORE_DB"
  echo "  MinIO bucket: $MINIO_RESTORE_BUCKET"
else
  echo
  echo "Cleaning up temporary restore targets..."

  docker compose exec -T "$DB_SERVICE" \
    dropdb \
    -U "$DB_USER" \
    --if-exists \
    --force \
    "$RESTORE_DB"

  mc rb \
    --force \
    "local/$MINIO_RESTORE_BUCKET"

  echo "Temporary restore targets deleted."
fi

touch "$BACKUP_DIR/BACKUP_VERIFIED"

echo
echo "======================================"
echo " Backup verification succeeded"
echo "======================================"
echo
echo "Verification summary:"
echo "  Backup mode:     $BACKUP_MODE"
echo "  Materials:       $MATERIAL_COUNT"
echo "  Material nodes:  $NODE_COUNT"
echo "  Material assets: $ASSET_COUNT"
echo "  Outbox events:   $OUTBOX_COUNT"
echo
echo "Created:"
echo "  $BACKUP_DIR/BACKUP_VERIFIED"
echo
echo "Your live database ($DB_NAME) and bucket ($MINIO_SOURCE_BUCKET) were NOT modified."
