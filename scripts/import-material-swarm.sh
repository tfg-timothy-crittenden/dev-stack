#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
cd "$PROJECT_ROOT"

STACK="tfg-prod"
NETWORK="tfg-prod-overlay"
DB_NAME="material_db"
BUCKET="toefl"

MC_IMAGE="pgsty/mc:RELEASE.2026-12-07T07-00-00Z"
MC_SERVICE="tfg-material-import-$$"

VALIDATE_ONLY=false
MC_CREATED=false

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

if [[ "${1:-}" == "--validate" ]]; then
  VALIDATE_ONLY=true
  shift
fi

BACKUP_DIR="${1:-}"

[[ $# -eq 1 && -d "$BACKUP_DIR" ]] || fail \
  "Usage: $0 [--validate] backups/material/<timestamp>"

BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd -P)"

for marker in BACKUP_COMPLETE BACKUP_VERIFIED BACKUP_MODE; do
  [[ -f "$BACKUP_DIR/$marker" ]] || fail \
    "Missing backup marker: $marker"
done

[[ "$(cat "$BACKUP_DIR/BACKUP_MODE")" == "catalogue-only" ]] \
  || fail "Only catalogue-only backups are supported."

[[ -s "$BACKUP_DIR/material-db.dump" ]] \
  || fail "Database dump missing or empty."

[[ -d "$BACKUP_DIR/minio/$BUCKET" ]] \
  || fail "MinIO backup directory missing."

command -v python3 >/dev/null \
  || fail "python3 is required."

[[ "$(docker info --format '{{.Swarm.ControlAvailable}}')" == "true" ]] \
  || fail "Run this script on a Swarm manager."

NODE_ID="$(docker info --format '{{.Swarm.NodeID}}')"

[[ "$(docker node inspect "$NODE_ID" \
  --format '{{index .Spec.Labels "stateful"}}')" == "true" ]] \
  || fail "Run this script on the stateful manager."

[[ -f .env.prod ]] || fail ".env.prod is missing."

set -a
source .env.prod
set +a

: "${MINIO_ROOT_USER:?Missing MINIO_ROOT_USER}"
: "${MINIO_ROOT_PASSWORD:?Missing MINIO_ROOT_PASSWORD}"

WORK_DIR="$(mktemp -d)"

cleanup() {
  local status=$?
  trap - EXIT

  if [[ "$MC_CREATED" == true ]]; then
    docker service rm "$MC_SERVICE" >/dev/null 2>&1 \
      || echo "WARNING: Remove temporary service $MC_SERVICE manually."
  fi

  rm -rf "$WORK_DIR"

  if (( status != 0 )); then
    echo "Import did not complete successfully." >&2
    echo "Keep application services stopped and inspect the destination." >&2
  fi

  exit "$status"
}

trap cleanup EXIT

echo "Checking bootstrap state..."

for service in caddy frontend gateway user-service \
  classroom-service material-service; do

  replicas="$(docker service inspect "${STACK}_${service}" \
    --format '{{.Spec.Mode.Replicated.Replicas}}')"

  [[ "$replicas" == "0" ]] \
    || fail "${service} must have zero replicas."

  tasks="$(docker service ps -q --no-trunc "${STACK}_${service}")"

  for task in $tasks; do
    state="$(docker inspect --type task \
      --format '{{.Status.State}}' "$task")"

    case "$state" in
      complete|shutdown|failed|rejected|remove|orphaned)
        ;;
      *)
        fail "$service has a non-terminal task: $state"
        ;;
    esac
  done
done

local_container() {
  local service="$1"
  local cid

  cid="$(docker ps -q \
    --filter "label=com.docker.swarm.service.name=${STACK}_${service}")"

  [[ -n "$cid" && "$cid" != *$'\n'* ]] \
    || fail "Expected one local container for $service."

  printf '%s\n' "$cid"
}

DB_CID="$(local_container material-db)"
KAFKA_CID="$(local_container kafka)"

DB_USER="$(docker exec "$DB_CID" printenv POSTGRES_USER)"

[[ "$(docker exec "$DB_CID" printenv POSTGRES_DB)" == "$DB_NAME" ]] \
  || fail "Unexpected destination database."

db_query() {
  docker exec -i "$DB_CID" \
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

echo "Checking Kafka Connect..."

docker exec "$KAFKA_CID" curl -fsS \
  --connect-timeout 5 --max-time 30 \
  http://kafka-connect:8083/connectors \
  > "$WORK_DIR/connectors.json"

python3 - "$WORK_DIR/connectors.json" <<'PYTHON'
import json
import sys

with open(sys.argv[1]) as file:
    connectors = json.load(file)

if not isinstance(connectors, list) or connectors:
    sys.exit("ERROR: Expected no registered CDC connectors.")
PYTHON

echo "Validating PostgreSQL archive..."

docker exec -i "$DB_CID" pg_restore -l \
  < "$BACKUP_DIR/material-db.dump" >/dev/null

echo "Starting temporary MinIO client..."

docker service create \
  --name "$MC_SERVICE" \
  --network "$NETWORK" \
  --constraint "node.id==$NODE_ID" \
  --restart-condition none \
  --mount "type=bind,source=$BACKUP_DIR,target=/backup,readonly" \
  --env MINIO_ROOT_USER \
  --env MINIO_ROOT_PASSWORD \
  --entrypoint /bin/sh \
  --detach=true \
  "$MC_IMAGE" -c 'sleep 3600' >/dev/null

MC_CREATED=true
MC_CID=""
deadline=$((SECONDS + 120))

until [[ -n "$MC_CID" ]]; do
  MC_CID="$(docker ps -q \
    --filter "label=com.docker.swarm.service.name=$MC_SERVICE")"

  if [[ -z "$MC_CID" ]]; then
    (( SECONDS < deadline )) \
      || fail "MinIO client startup timeout."

    sleep 3
  fi
done

docker exec "$MC_CID" sh -c '
  mc alias set local http://minio:9000 \
    "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD"
' >/dev/null

mc() {
  docker exec -i "$MC_CID" mc "$@"
}

echo "Checking destination MinIO storage..."

mc ls --json local > "$WORK_DIR/buckets.json"

BUCKET_EXISTS="$(python3 - "$WORK_DIR/buckets.json" "$BUCKET" <<'PYTHON'
import json
import sys

path, bucket = sys.argv[1:]
exists = False

with open(path) as file:
    for line in file:
        obj = json.loads(line)

        if obj.get("status") != "success":
            sys.exit("ERROR: MinIO listing failed.")

        if obj.get("key", "").rstrip("/") == bucket:
            exists = True

print("yes" if exists else "no")
PYTHON
)"

if [[ "$BUCKET_EXISTS" == "yes" ]]; then
  mc ls --recursive --json "local/$BUCKET" \
    > "$WORK_DIR/existing-objects.json"

  [[ ! -s "$WORK_DIR/existing-objects.json" ]] \
    || fail "Destination MinIO bucket is not empty."
fi

echo
echo "Preflight validation passed."
echo "Database: $DB_NAME"
echo "Bucket:   $BUCKET"
echo "Backup:   $BACKUP_DIR"

if [[ "$VALIDATE_ONLY" == true ]]; then
  echo "Validation complete. No catalogue data imported."
  exit 0
fi

read -r -p "Type IMPORT CATALOGUE to continue: " confirmation

[[ "$confirmation" == "IMPORT CATALOGUE" ]] \
  || fail "Import cancelled."

echo "Restoring PostgreSQL..."

docker exec -i "$DB_CID" pg_restore \
  --exit-on-error \
  --single-transaction \
  --no-owner \
  --no-privileges \
  -U "$DB_USER" \
  -d "$DB_NAME" \
  < "$BACKUP_DIR/material-db.dump"

OUTBOX_COUNT="$(db_query \
  "SELECT count(*) FROM public.outbox_event;")"

[[ "$OUTBOX_COUNT" == "0" ]] \
  || fail "Imported catalogue contains historical outbox events."

echo "Restoring MinIO assets..."

mc mb --ignore-existing "local/$BUCKET"

mc mirror "/backup/minio/$BUCKET" "local/$BUCKET"

echo "Verifying imported catalogue..."

db_query "
  SELECT json_build_object(
    'id', id,
    'key', storage_key,
    'size', file_size_bytes,
    'kind', kind
  )
  FROM public.material_asset
  ORDER BY id;
" > "$WORK_DIR/database.json"

mc ls --recursive --json "local/$BUCKET" \
  > "$WORK_DIR/minio.json"

python3 "$SCRIPT_DIR/verify-material-assets.py" \
  "$WORK_DIR/database.json" "$WORK_DIR/minio.json"

echo
echo "Catalogue summary:"
echo "Materials: $(db_query 'SELECT count(*) FROM public.material;')"
echo "Nodes:     $(db_query 'SELECT count(*) FROM public.material_node;')"
echo "Assets:    $(db_query 'SELECT count(*) FROM public.material_asset;')"
echo "Outbox:    $OUTBOX_COUNT"

echo
echo "Catalogue import completed."
echo "Application services remain stopped."
echo "Continue with database initialisation and CDC registration."
