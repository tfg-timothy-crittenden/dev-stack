#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"

cd "$PROJECT_ROOT"

ENVIRONMENT="${1:-dev}"
if [[ "$ENVIRONMENT" == "prod" ]]; then
  CONNECT_URL="${CONNECT_URL:-http://kafka-connect:8083}"
else
  CONNECT_URL="${CONNECT_URL:-http://localhost:18084}"
fi
TIMEOUT="${CONNECT_TIMEOUT:-120}"

case "$ENVIRONMENT" in
  dev)
    export USER_DB_USER="${USER_DB_USER:-myuser}"
    export USER_DB_PASSWORD="${USER_DB_PASSWORD:-secret}"

    export CLASSROOM_DB_USER="${CLASSROOM_DB_USER:-myuser}"
    export CLASSROOM_DB_PASSWORD="${CLASSROOM_DB_PASSWORD:-secret}"

    export MATERIAL_DB_USER="${MATERIAL_DB_USER:-myuser}"
    export MATERIAL_DB_PASSWORD="${MATERIAL_DB_PASSWORD:-secret}"
    ;;

  prod)
    set -a
    source .env.prod
    set +a
    ;;

  *)
    echo "Usage: $0 [dev|prod]" >&2
    exit 1
    ;;
esac

required_vars=(
  USER_DB_USER
  USER_DB_PASSWORD
  CLASSROOM_DB_USER
  CLASSROOM_DB_PASSWORD
  MATERIAL_DB_USER
  MATERIAL_DB_PASSWORD
)

for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "ERROR: Missing variable $var" >&2
    exit 1
  fi
done

connect_api() {
  if [[ "$ENVIRONMENT" == "prod" ]]; then
    local cid

    cid="$(docker ps -q \
      --filter "label=com.docker.swarm.service.name=tfg-prod_kafka")"

    if [[ -z "$cid" ]]; then
      echo "ERROR: Kafka container not found." >&2
      return 1
    fi

    docker exec -i "$cid" curl -fsS \
      --connect-timeout 5 \
      --max-time 30 \
      "$@"
  else
    curl -fsS \
      --connect-timeout 5 \
      --max-time 30 \
      "$@"
  fi
}

wait_for_connect() {
  local deadline=$((SECONDS + TIMEOUT))

  echo "Waiting for Kafka Connect..."

  until connect_api "$CONNECT_URL/connector-plugins" \
    2>/dev/null | python3 -c '
import json, sys

plugins = json.load(sys.stdin)

sys.exit(0 if any(
    p["class"] ==
    "io.debezium.connector.postgresql.PostgresConnector"
    for p in plugins
) else 1)
' 2>/dev/null; do

    if (( SECONDS >= deadline )); then
      echo "ERROR: Kafka Connect readiness timeout." >&2
      return 1
    fi

    sleep 3
  done

  echo "Kafka Connect is ready."
}

wait_for_connector() {
  local name="$1"
  local deadline=$((SECONDS + TIMEOUT))

  until connect_api "$CONNECT_URL/connectors/$name/status" \
    2>/dev/null | python3 -c '
import json, sys

status = json.load(sys.stdin)

tasks = status.get("tasks", [])

ready = (
    status["connector"]["state"] == "RUNNING"
    and bool(tasks)
    and all(t["state"] == "RUNNING" for t in tasks)
)

sys.exit(0 if ready else 1)
' 2>/dev/null; do

    if (( SECONDS >= deadline )); then
      echo "ERROR: $name did not reach RUNNING state." >&2
      return 1
    fi

    sleep 3
  done

  echo "$name and its tasks are RUNNING."
}

register_connector() {
  local service="$1"
  local name="${service}-outbox-connector"
  local template="debezium/${name}.json"

  echo
  echo "Registering $name..."

  python3 - "$template" "$service" <<'PYTHON' |
import json
import os
import sys

template, service = sys.argv[1:]
prefix = service.upper()

with open(template, encoding="utf-8") as file:
    config = json.load(file)["config"]

config["database.user"] = os.environ[
    f"{prefix}_DB_USER"
]

config["database.password"] = os.environ[
    f"{prefix}_DB_PASSWORD"
]

config["database.port"] = "5432"

print(json.dumps(config))
PYTHON
    connect_api \
      -X PUT \
      -H "Content-Type: application/json" \
      --data-binary @- \
      "$CONNECT_URL/connectors/$name/config" \
      > /dev/null

  wait_for_connector "$name"
}

wait_for_connect

for service in user classroom material; do
  register_connector "$service"
done

echo
echo "All three Debezium connectors are running."
