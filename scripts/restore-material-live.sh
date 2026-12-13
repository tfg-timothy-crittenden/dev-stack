
#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-cdc.sh"
source "$SCRIPT_DIR/material-integrity.sh"
source "$SCRIPT_DIR/material-dependencies.sh"

BACKUP_DIR="${1:-}"

TEMP_DB_DUMP="/tmp/material-db-restore.dump"

RESTORE_STARTED=false

cleanup() {
  local exit_code=$?

  docker compose exec -T "$DB_SERVICE" \
    rm -f "$TEMP_DB_DUMP" >/dev/null 2>&1 || true

  if [[ "$exit_code" -ne 0 && "$RESTORE_STARTED" == true ]]; then
    echo
    echo "ERROR: Restore did not complete successfully."
    echo "Material service or CDC connector may remain stopped."
    echo "Inspect the error and safety backup."
    echo "Do not restart services until consistency is confirmed."
  fi
}

if [[ -z "$BACKUP_DIR" ]]; then
  echo "Usage:"
  echo "  bash scripts/restore-material-live.sh backups/material/<timestamp>"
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

# Ensure the selected backup is accessible inside the client
case "$BACKUP_DIR" in
  "$BACKUP_ROOT"/*)
    BACKUP_RELATIVE_PATH="${BACKUP_DIR#"$BACKUP_ROOT"/}"
    ;;
  *)
    echo "ERROR: Backup must be inside BACKUP_ROOT."
    exit 1
    ;;
esac

# Validate backup markers
if [[ ! -f "$BACKUP_DIR/BACKUP_COMPLETE" ]]; then
  echo "ERROR: Backup is incomplete."
  exit 1
fi

if [[ ! -f "$BACKUP_DIR/BACKUP_VERIFIED" ]]; then
  echo "ERROR: Backup has not passed verification."
  exit 1
fi

# Only catalogue migration is supported
if [[ ! -f "$BACKUP_DIR/BACKUP_MODE" ]]; then
  echo "ERROR: Backup mode metadata is missing."
  exit 1
fi

BACKUP_MODE="$(cat "$BACKUP_DIR/BACKUP_MODE")"

if [[ "$BACKUP_MODE" != "catalogue-only" ]]; then
  echo "ERROR: This script only supports catalogue-only backups."
  echo "Full disaster recovery requires a separate procedure."
  exit 1
fi

SOURCE_DB_DUMP="$BACKUP_DIR/material-db.dump"

if [[ ! -f "$SOURCE_DB_DUMP" ]]; then
  echo "ERROR: Database dump not found."
  exit 1
fi

load_database_config
load_minio_config

SOURCE_MINIO_DIR="$BACKUP_DIR/minio/$MINIO_BUCKET"

if [[ ! -d "$SOURCE_MINIO_DIR" ]]; then
  echo "ERROR: MinIO backup not found:"
  echo "  $SOURCE_MINIO_DIR"
  exit 1
fi

# Check host dependencies
if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 is required for CDC management."
  exit 1
fi

# Query the target material database
live_query() {
  docker compose exec -T "$DB_SERVICE" \
    psql \
    -X \
    -A \
    -t \
    -v ON_ERROR_STOP=1 \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -c "$1"
}

echo
echo "=================================================="
echo "        LIVE MATERIAL CATALOGUE RESTORE"
echo "=================================================="
echo
echo "WARNING: This operation will replace:"
echo
echo "  PostgreSQL database: $DB_NAME"
echo "  MinIO bucket:        $MINIO_BUCKET"
echo "  CDC replication slot: $CDC_SLOT"
echo "  CDC connector offsets: $CDC_CONNECTOR"
echo
echo "Environment configuration:"
echo "  Compose file: $COMPOSE_FILE"
echo "  Environment:  $COMPOSE_ENV_FILES"
echo
echo "Restore source:"
echo "  $BACKUP_DIR"
echo
echo "Backup mode: $BACKUP_MODE"
echo
echo "Existing Kafka events will NOT be removed."
echo "Downstream service state will NOT be restored."
echo

# Reject destinations with existing classroom dependencies
verify_destination_dependencies

read -r -p "Type RESTORE MATERIAL LIVE to continue: " CONFIRMATION

if [[ "$CONFIRMATION" != "RESTORE MATERIAL LIVE" ]]; then
  echo "Restore cancelled."
  exit 1
fi

# Until downstream reconciliation is implemented,
# prevent execution of the destructive migration.
echo
echo "ERROR: Live catalogue restoration is not enabled yet."
echo "Downstream consistency and pending event checks are required."
exit 1

# Destructive restoration workflow.
# The safety guard above must remain until all checks are implemented.

trap cleanup EXIT

echo
echo "Validating PostgreSQL archive..."

docker compose cp \
  "$SOURCE_DB_DUMP" \
  "$DB_SERVICE:$TEMP_DB_DUMP"

docker compose exec -T "$DB_SERVICE" \
  pg_restore -l "$TEMP_DB_DUMP" >/dev/null

echo
echo "Checking MinIO connectivity..."

mc ls "local/$MINIO_BUCKET" >/dev/null

mc ls \
  --recursive \
  "/backups/$BACKUP_RELATIVE_PATH/minio/$MINIO_BUCKET" \
  >/dev/null

echo
echo "Checking CDC health..."

cdc_wait_for_state RUNNING
cdc_wait_for_slot active

RESTORE_STARTED=true

echo
echo "Stopping material-service..."

docker compose stop "$MATERIAL_SERVICE"

# Pending event verification must be added here.
# All other material-service instances must also be stopped.

echo
echo "Creating full safety backup..."

bash "$SCRIPT_DIR/backup-material.sh"

echo
echo "Safety backup completed."

echo
echo "Stopping material CDC..."

cdc_stop

echo
echo "Removing obsolete CDC state..."

cdc_reset_offsets
cdc_drop_slot

echo
echo "=================================================="
echo " Restoring PostgreSQL"
echo "=================================================="

docker compose exec -T "$DB_SERVICE" \
  dropdb \
  -U "$DB_USER" \
  --if-exists \
  --force \
  "$DB_NAME"

docker compose exec -T "$DB_SERVICE" \
  createdb \
  -U "$DB_USER" \
  "$DB_NAME"

docker compose exec -T "$DB_SERVICE" \
  pg_restore \
  --exit-on-error \
  --no-owner \
  --no-privileges \
  -U "$DB_USER" \
  -d "$DB_NAME" \
  "$TEMP_DB_DUMP"

echo
echo "Database restoration complete."

echo
echo "Validating restored database..."

MATERIAL_COUNT="$(live_query \
  "SELECT COUNT(*) FROM public.material;")"

NODE_COUNT="$(live_query \
  "SELECT COUNT(*) FROM public.material_node;")"

ASSET_COUNT="$(live_query \
  "SELECT COUNT(*) FROM public.material_asset;")"

OUTBOX_COUNT="$(live_query \
  "SELECT COUNT(*) FROM public.outbox_event;")"

echo "  Materials:       $MATERIAL_COUNT"
echo "  Material nodes:  $NODE_COUNT"
echo "  Material assets: $ASSET_COUNT"
echo "  Outbox events:   $OUTBOX_COUNT"

if [[ "$OUTBOX_COUNT" != "0" ]]; then
  echo "ERROR: Restored catalogue contains historical outbox events."
  exit 1
fi

echo
echo "=================================================="
echo " Restoring MinIO"
echo "=================================================="

mc rb \
  --force \
  "local/$MINIO_BUCKET"

mc mb "local/$MINIO_BUCKET"

mc mirror \
  "/backups/$BACKUP_RELATIVE_PATH/minio/$MINIO_BUCKET" \
  "local/$MINIO_BUCKET"

echo
echo "MinIO restoration complete."

# Verify restored database-to-MinIO consistency
verify_asset_integrity "$DB_NAME" "$MINIO_BUCKET"
# Downstream projection reconciliation must also be completed.

echo
echo "Reinitialising material CDC..."

cdc_resume

echo
echo "Starting material-service..."

docker compose start "$MATERIAL_SERVICE"

RESTORE_STARTED=false

echo
echo "=================================================="
echo " LIVE MATERIAL CATALOGUE RESTORE COMPLETE"
echo "=================================================="
echo
echo "Restored from:"
echo "  $BACKUP_DIR"
echo
echo "Restored catalogue:"
echo "  Materials:       $MATERIAL_COUNT"
echo "  Material nodes:  $NODE_COUNT"
echo "  Material assets: $ASSET_COUNT"
echo "  Outbox events:   $OUTBOX_COUNT"
echo
echo "CDC connector and replication slot are active."
echo "A full safety backup was created before restoration."
echo
echo "Check application health before resuming normal use."
