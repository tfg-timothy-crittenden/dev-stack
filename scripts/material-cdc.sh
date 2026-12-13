
#!/usr/bin/env bash

# Requires material-common.sh to be sourced first.

CDC_SERVICE="kafka-connect"
CDC_CONNECTOR="material-outbox-connector"
CDC_SLOT="material_outbox_slot"
CDC_PUBLICATION="material_outbox_publication"

CDC_TIMEOUT="${CDC_TIMEOUT:-120}"
CDC_POLL_INTERVAL=2

# Execute a Kafka Connect REST API request
cdc_api() {
  docker compose exec -T "$CDC_SERVICE" \
    curl -fsS \
    --connect-timeout 5 \
    --max-time 10 \
    "$@"
}

# Retrieve connector status
cdc_status() {
  cdc_api \
    "http://localhost:8083/connectors/$CDC_CONNECTOR/status"
}

# Check connector and task states
cdc_has_state() {
  local expected="$1"

  cdc_status | python3 -c '
import json
import sys

expected = sys.argv[1]
status = json.load(sys.stdin)

connector_state = status["connector"]["state"]
tasks = status.get("tasks", [])

if expected == "STOPPED":
    valid = connector_state == "STOPPED" and not tasks
else:
    valid = (
        connector_state == expected
        and bool(tasks)
        and all(task["state"] == expected for task in tasks)
    )

sys.exit(0 if valid else 1)
' "$expected"
}

# Wait for the connector to reach a given state
cdc_wait_for_state() {
  local expected="$1"
  local start_time="$SECONDS"

  echo "Waiting for connector state: $expected"

  while true; do
    if cdc_has_state "$expected"; then
      echo "Connector state confirmed: $expected"
      return 0
    fi

    if (( SECONDS - start_time >= CDC_TIMEOUT )); then
      echo "ERROR: Connector state transition timed out." >&2
      cdc_status >&2 || true
      return 1
    fi

    sleep "$CDC_POLL_INTERVAL"
  done
}

# Retrieve replication slot state
cdc_slot_state() {
  docker compose exec -T "$DB_SERVICE" \
    psql \
    -X \
    -A \
    -t \
    -v ON_ERROR_STOP=1 \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -c "
      SELECT CASE
        WHEN active THEN 'active'
        ELSE 'inactive'
      END
      FROM pg_replication_slots
      WHERE slot_name = '$CDC_SLOT'
        AND database = current_database();
    "
}

# Wait for the replication slot to reach a given state
cdc_wait_for_slot() {
  local expected="$1"
  local start_time="$SECONDS"
  local current

  echo "Waiting for replication slot: $expected"

  while true; do
    current="$(cdc_slot_state)" || return 1

    if [[ "$current" == "$expected" ]]; then
      echo "Replication slot state confirmed: $expected"
      return 0
    fi

    if (( SECONDS - start_time >= CDC_TIMEOUT )); then
      echo "ERROR: Replication slot transition timed out." >&2
      return 1
    fi

    sleep "$CDC_POLL_INTERVAL"
  done
}

# Stop only the material connector
cdc_stop() {
  echo "Stopping connector: $CDC_CONNECTOR"

  cdc_api \
    -X PUT \
    "http://localhost:8083/connectors/$CDC_CONNECTOR/stop" \
    || return 1

  cdc_wait_for_state STOPPED || return 1
  cdc_wait_for_slot inactive || return 1

  echo "Material CDC stopped successfully."
}

# Resume only the material connector
cdc_resume() {
  echo "Resuming connector: $CDC_CONNECTOR"

  cdc_api \
    -X PUT \
    "http://localhost:8083/connectors/$CDC_CONNECTOR/resume" \
    || return 1

  cdc_wait_for_state RUNNING || return 1
  cdc_wait_for_slot active || return 1

  echo "Material CDC resumed successfully."
}

# Remove the obsolete material replication slot
cdc_drop_slot() {
  local current

  if ! cdc_has_state STOPPED; then
    echo "ERROR: Connector must be stopped before dropping its slot." >&2
    return 1
  fi

  current="$(cdc_slot_state)" || return 1

  case "$current" in
    active)
      echo "ERROR: Cannot drop an active replication slot." >&2
      return 1
      ;;
    "")
      echo "Replication slot does not exist."
      return 0
      ;;
    inactive)
      echo "Dropping replication slot: $CDC_SLOT"
      ;;
    *)
      echo "ERROR: Unexpected replication slot state." >&2
      return 1
      ;;
  esac

  docker compose exec -T "$DB_SERVICE" \
    psql \
    -X \
    -v ON_ERROR_STOP=1 \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -c "
      SELECT pg_drop_replication_slot(slot_name)
      FROM pg_replication_slots
      WHERE slot_name = '$CDC_SLOT'
        AND database = current_database()
        AND NOT active;
    " || return 1

  current="$(cdc_slot_state)" || return 1

  if [[ -n "$current" ]]; then
    echo "ERROR: Replication slot still exists." >&2
    return 1
  fi

  echo "Replication slot removed successfully."
}

# Retrieve persisted connector offsets
cdc_offsets() {
  cdc_api \
    "http://localhost:8083/connectors/$CDC_CONNECTOR/offsets"
}

# Reset the material connector's persisted offsets
cdc_reset_offsets() {
  if ! cdc_has_state STOPPED; then
    echo "ERROR: Connector must be stopped before resetting offsets." >&2
    return 1
  fi

  echo "Resetting offsets for: $CDC_CONNECTOR"

  cdc_api \
    -X DELETE \
    "http://localhost:8083/connectors/$CDC_CONNECTOR/offsets" \
    || return 1

  if ! cdc_offsets | python3 -c '
import json
import sys

data = json.load(sys.stdin)
sys.exit(0 if data.get("offsets") == [] else 1)
'; then
    echo "ERROR: Connector offset reset could not be verified." >&2
    return 1
  fi

  echo "Connector offsets reset successfully."
}
