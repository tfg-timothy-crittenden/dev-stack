#!/usr/bin/env bash

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$PROJECT_ROOT"

export COMPOSE_FILE=docker-compose.yml
export COMPOSE_ENV_FILES=.env.dev

INIT=false
BACKUP_DIR=""

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

case "${1:-}" in
  --init)
    [[ $# -eq 2 ]] || fail \
      "Usage: $0 --init backups/material/<timestamp>"
    INIT=true
    BACKUP_DIR="$2"
    ;;
  "")
    [[ $# -eq 0 ]] || fail "Unexpected arguments."
    ;;
  *)
    fail "Usage: $0 [--init backups/material/<timestamp>]"
    ;;
esac

for command in docker curl python3; do
  command -v "$command" >/dev/null \
    || fail "$command is required."
done

docker info >/dev/null 2>&1 \
  || fail "Docker is not running."

docker compose version >/dev/null \
  || fail "Docker Compose is required."

if [[ "$INIT" == true ]]; then
  [[ -d "$BACKUP_DIR" ]] \
    || fail "Backup directory does not exist."

  for marker in BACKUP_COMPLETE BACKUP_VERIFIED BACKUP_MODE; do
    [[ -f "$BACKUP_DIR/$marker" ]] \
      || fail "Missing backup marker: $marker"
  done

  [[ "$(cat "$BACKUP_DIR/BACKUP_MODE")" == "catalogue-only" ]] \
    || fail "A catalogue-only backup is required."

  [[ -s "$BACKUP_DIR/material-db.dump" ]] \
    || fail "Database dump missing or empty."
fi

if [[ ! -f .env.dev ]]; then
  cp .env.dev.example .env.dev
  chmod 600 .env.dev
  echo "Created .env.dev from template."
fi

docker compose config --quiet

# Build the six application images from the source code included in the submission.
# Infrastructure images are still downloaded from their upstream registries.
echo "Building application images from source..."
docker compose build eureka user-service classroom-service material-service gateway frontend

wait_for_health() {
  local name="$1"
  local port="$2"
  local deadline=$((SECONDS + 180))

  echo "Waiting for $name..."

  until curl -fsS --max-time 5 \
    "http://localhost:$port/actuator/health" 2>/dev/null |
    python3 -c '
import json, sys
sys.exit(0 if json.load(sys.stdin).get("status") == "UP" else 1)
' 2>/dev/null; do

    if (( SECONDS >= deadline )); then
      docker compose logs --tail=80 "$name" >&2 || true
      fail "$name did not become healthy."
    fi

    sleep 3
  done

  echo "$name is healthy."
}

wait_for_connect() {
  local deadline=$((SECONDS + 180))

  echo "Waiting for Kafka Connect..."

  until curl -fsS --max-time 5 \
    http://localhost:18084/connectors >/dev/null 2>&1; do

    (( SECONDS < deadline )) \
      || fail "Kafka Connect did not become available."

    sleep 3
  done

  echo "Kafka Connect is available."
}

wait_for_eureka() {
  local service="$1"
  local deadline=$((SECONDS + 180))

  echo "Waiting for Eureka registration: $service..."

  until curl -fsS --max-time 5 \
    -H 'Accept: application/json' \
    "http://localhost:8761/eureka/apps/$service" 2>/dev/null |
    python3 -c '
import json, sys

app = json.load(sys.stdin).get("application", {})
instances = app.get("instance", [])

if isinstance(instances, dict):
    instances = [instances]

sys.exit(0 if any(
    instance.get("status") == "UP"
    for instance in instances
) else 1)
' 2>/dev/null; do

    (( SECONDS < deadline )) \
      || fail "$service did not register with Eureka."

    sleep 3
  done

  echo "$service registered with Eureka."
}

verify_connectors() {
  local service
  local connector
  local deadline

  for service in user classroom material; do
    connector="${service}-outbox-connector"
    deadline=$((SECONDS + 120))

    echo "Checking $connector..."

    until curl -fsS --max-time 5 \
      "http://localhost:18084/connectors/$connector/status" \
      2>/dev/null |
      python3 -c '
import json, sys

data = json.load(sys.stdin)
tasks = data.get("tasks", [])

healthy = (
    data.get("connector", {}).get("state") == "RUNNING"
    and bool(tasks)
    and all(task.get("state") == "RUNNING" for task in tasks)
)

sys.exit(0 if healthy else 1)
' 2>/dev/null; do

      if (( SECONDS >= deadline )); then
        curl -sS --max-time 5 \
          "http://localhost:18084/connectors/$connector/status" \
          >&2 || true
        fail "$connector is not healthy."
      fi

      sleep 3
    done

    echo "$connector and its tasks are RUNNING."
  done
}

db_query() {
  local service="$1"
  local database="$2"
  local query="$3"

  docker compose exec -T "$service" \
    psql -X -A -t -v ON_ERROR_STOP=1 \
    -U myuser -d "$database" -c "$query"
}

verify_empty_database() {
  local service="$1"
  local database="$2"

  local count
  count="$(db_query "$service" "$database" \
    "SELECT count(*) FROM information_schema.tables
     WHERE table_schema NOT IN
     ('pg_catalog', 'information_schema');")"

  [[ "$count" == "0" ]] \
    || fail "$database is not empty. Initialisation requires fresh databases."
}

verify_empty_outboxes() {
  local user_count
  local classroom_count
  local material_count

  user_count="$(db_query user-db user_db \
    'SELECT count(*) FROM public.outbox_event;')"

  classroom_count="$(db_query classroom-db classroom_db \
    'SELECT count(*) FROM public.integration_outbox;')"

  material_count="$(db_query material-db material_db \
    'SELECT count(*) FROM public.outbox_event;')"

  [[ "$user_count" == "0" ]] \
    || fail "User outbox is not empty."

  [[ "$classroom_count" == "0" ]] \
    || fail "Classroom outbox is not empty."

  [[ "$material_count" == "0" ]] \
    || fail "Material outbox is not empty."

  echo "All outbox tables are empty."
}

verify_demo_users() {
  local actual
  local expected

  actual="$(db_query user-db user_db \
    "SELECT id || ':' || username
     FROM users ORDER BY id;")"

  expected=$'1:jsmith\n2:mdoe\n3:rjohnson'

  [[ "$actual" == "$expected" ]] \
    || fail "Demonstration user IDs do not match classroom seed data."

  echo "Demonstration user IDs verified."
}

if [[ "$INIT" == true ]]; then
  existing="$(docker compose ps -a -q)"

  [[ -z "$existing" ]] \
    || fail "Initialisation requires a fresh Compose installation."
fi

echo
echo "Starting local infrastructure..."

docker compose up -d --no-build \
  --wait --wait-timeout 180 \
  user-db classroom-db material-db \
  zookeeper kafka kafka-connect \
  minio eureka mailpit \
  tempo loki prometheus grafana alloy kafka-ui

wait_for_connect

if [[ "$INIT" == true ]]; then

  echo
  echo "Checking fresh databases..."

  verify_empty_database user-db user_db
  verify_empty_database classroom-db classroom_db
  verify_empty_database material-db material_db

  echo
  echo "Importing material catalogue..."

  bash scripts/import-material-local.sh "$BACKUP_DIR"

  echo
  echo "Initialising user and classroom schemas..."

  docker compose up -d --no-build user-service
  wait_for_health user-service 18081

  docker compose up -d --no-build classroom-service
  wait_for_health classroom-service 18083

  echo
  echo "Stopping services before CDC initialisation..."

  docker compose stop user-service classroom-service

  verify_empty_outboxes

  echo
  echo "Registering Debezium connectors..."

  bash scripts/register-debezium-connectors.sh dev

  verify_connectors

  echo
  echo "Creating local demonstration accounts..."

  bash scripts/seed-demo-users.sh

  verify_demo_users

else

  echo
  echo "Checking existing CDC configuration..."

  verify_connectors

fi

echo
echo "Starting user and classroom services..."

docker compose up -d --no-build user-service
wait_for_health user-service 18081
wait_for_eureka USER-SERVICE

docker compose up -d --no-build classroom-service
wait_for_health classroom-service 18083
wait_for_eureka CLASSROOM-SERVICE

echo
echo "Starting material service..."

docker compose up -d --no-build material-service
wait_for_health material-service 18082
wait_for_eureka MATERIAL-SERVICE

echo
echo "Starting gateway and frontend..."

docker compose up -d --no-build gateway
wait_for_health gateway 8080
wait_for_eureka TFG-GATEWAY

echo "Waiting for Material Service routing through gateway..."

deadline=$((SECONDS + 120))

until [[ "$(curl -s --max-time 5   -o /dev/null -w '%{http_code}'   http://localhost:8080/materials/api/toefl-speaking/sections-summaries)" == "401" ]]; do

  (( SECONDS < deadline ))     || fail "Material Service is not reachable through gateway."

  sleep 2
done

echo "Material Service is reachable through gateway."

docker compose up -d --no-build frontend

deadline=$((SECONDS + 60))

until curl -fsS --max-time 5 \
  http://localhost:3000/ >/dev/null 2>&1; do

  (( SECONDS < deadline )) \
    || fail "Frontend did not become available."

  sleep 2
done

verify_connectors

if [[ "$INIT" == true ]]; then
  echo
  echo "Initialising demonstration material assignments..."
  bash scripts/seed-demo-materials.sh

  echo "Waiting for demonstration material projections..."

  deadline=$((SECONDS + 120))

  until [[ "$(db_query classroom-db classroom_db     "SELECT COUNT(*) FROM material_reference mr
     LEFT JOIN material_details md
       ON mr.material_id = md.material_id
     WHERE md.material_id IS NULL;")" == "0" ]]; do

    (( SECONDS < deadline ))       || fail "Material projections did not become available."

    sleep 2
  done

  echo "All assigned materials have corresponding projections."
fi

echo
echo "========================================"
echo " Local application started successfully"
echo "========================================"
echo
echo "Application:  http://localhost:3000"
echo "Mailpit:      http://localhost:8025"
echo "Grafana:      http://localhost:3001"
echo "Kafka UI:     http://localhost:8090"
echo "Eureka:       http://localhost:8761"
echo "MinIO:        http://localhost:9001"

if [[ "$INIT" == true ]]; then
  echo
  echo "Demonstration accounts:"
  echo "  jsmith   - STUDENT"
  echo "  mdoe     - TEACHER"
  echo "  rjohnson - ADMIN, TEACHER"
fi
