#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-integrity.sh"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

BACKUP_DIR="${1:-}"

[[ $# -eq 1 && -d "$BACKUP_DIR" ]] \
  || fail "Usage: $0 backups/material/<timestamp>"

BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd -P)"

case "$BACKUP_DIR" in
  "$BACKUP_ROOT"/*)
    BACKUP_RELATIVE_PATH="${BACKUP_DIR#"$BACKUP_ROOT"/}"
    ;;
  *)
    fail "Backup must be inside BACKUP_ROOT."
    ;;
esac

for marker in BACKUP_COMPLETE BACKUP_VERIFIED BACKUP_MODE; do
  [[ -f "$BACKUP_DIR/$marker" ]] \
    || fail "Missing backup marker: $marker"
done

[[ "$(cat "$BACKUP_DIR/BACKUP_MODE")" == "catalogue-only" ]] \
  || fail "Only catalogue-only backups are supported."

[[ -s "$BACKUP_DIR/material-db.dump" ]] \
  || fail "Database dump missing or empty."

load_database_config
load_minio_config

[[ "$DB_NAME" == "material_db" ]] \
  || fail "Unexpected destination database."

[[ -d "$BACKUP_DIR/minio/$MINIO_BUCKET" ]] \
  || fail "MinIO backup directory missing."

echo "Checking application state..."

RUNNING_SERVICES="$(docker compose ps --status running --services)"

for service in material-service classroom-service user-service gateway frontend; do
  if grep -Fxq "$service" <<< "$RUNNING_SERVICES"; then
    fail "$service must be stopped before initial import."
  fi
done

db_query() {
  docker compose exec -T "$DB_SERVICE" \
    psql -X -A -t -v ON_ERROR_STOP=1 \
    -U "$DB_USER" -d "$DB_NAME" -c "$1"
}

echo "Checking destination database..."

TABLE_COUNT="$(db_query "
  SELECT count(*)
  FROM information_schema.tables
  WHERE table_schema NOT IN
    ('pg_catalog', 'information_schema');
")"

[[ "$TABLE_COUNT" == "0" ]] \
  || fail "Destination database is not empty."

SLOT_COUNT="$(db_query "
  SELECT count(*)
  FROM pg_replication_slots
  WHERE database = current_database();
")"

[[ "$SLOT_COUNT" == "0" ]] \
  || fail "Destination database has replication slots."

echo "Checking CDC configuration..."

curl -fsS --max-time 10 \
  http://localhost:18084/connectors |
python3 -c '
import json, sys

connectors = json.load(sys.stdin)

if connectors != []:
    sys.exit("ERROR: Existing CDC connectors detected.")
'

echo "Validating PostgreSQL archive..."

docker compose exec -T "$DB_SERVICE" pg_restore -l \
  < "$BACKUP_DIR/material-db.dump" >/dev/null

echo "Checking MinIO destination..."

BUCKET_EXISTS="$(mc ls --json local |
python3 -c '
import json, sys

bucket = sys.argv[1]
exists = False

for line in sys.stdin:
    obj = json.loads(line)

    if obj.get("status") != "success":
        sys.exit("ERROR: MinIO listing failed.")

    if obj.get("key", "").rstrip("/") == bucket:
        exists = True

print("yes" if exists else "no")
' "$MINIO_BUCKET")"

if [[ "$BUCKET_EXISTS" == "yes" ]]; then
  OBJECTS="$(mc ls --recursive --json "local/$MINIO_BUCKET")"

  [[ -z "$OBJECTS" ]] \
    || fail "Destination MinIO bucket is not empty."
fi

echo "Restoring PostgreSQL catalogue..."

docker compose exec -T "$DB_SERVICE" \
  pg_restore \
  --exit-on-error \
  --single-transaction \
  --no-owner \
  --no-privileges \
  -U "$DB_USER" \
  -d "$DB_NAME" \
  < "$BACKUP_DIR/material-db.dump"

OUTBOX_COUNT="$(db_query \
  'SELECT count(*) FROM public.outbox_event;')"

[[ "$OUTBOX_COUNT" == "0" ]] \
  || fail "Imported catalogue contains historical outbox events."

echo "Restoring MinIO assets..."

mc mb --ignore-existing "local/$MINIO_BUCKET"

mc mirror \
  "/backups/$BACKUP_RELATIVE_PATH/minio/$MINIO_BUCKET" \
  "local/$MINIO_BUCKET"

verify_asset_integrity "$DB_NAME" "$MINIO_BUCKET"

echo
echo "Catalogue import complete."
echo "Materials: $(db_query 'SELECT count(*) FROM public.material;')"
echo "Nodes:     $(db_query 'SELECT count(*) FROM public.material_node;')"
echo "Assets:    $(db_query 'SELECT count(*) FROM public.material_asset;')"
echo "Outbox:    $OUTBOX_COUNT"
