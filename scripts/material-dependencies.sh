
#!/usr/bin/env bash

# Requires material-common.sh to be sourced first.

CLASSROOM_DB_SERVICE="classroom-db"

load_classroom_database_config() {
  CLASSROOM_DB_USER="$(docker compose exec -T \
    "$CLASSROOM_DB_SERVICE" printenv POSTGRES_USER)"

  CLASSROOM_DB_NAME="$(docker compose exec -T \
    "$CLASSROOM_DB_SERVICE" printenv POSTGRES_DB)"

  if [[ -z "$CLASSROOM_DB_USER" || -z "$CLASSROOM_DB_NAME" ]]; then
    echo "ERROR: Invalid classroom database configuration." >&2
    return 1
  fi
}

classroom_query() {
  docker compose exec -T "$CLASSROOM_DB_SERVICE" \
    psql \
    -X \
    -A \
    -t \
    -v ON_ERROR_STOP=1 \
    -U "$CLASSROOM_DB_USER" \
    -d "$CLASSROOM_DB_NAME" \
    -c "$1"
}

verify_destination_dependencies() {
  local assignments
  local projections

  load_classroom_database_config || return 1

  echo
  echo "======================================"
  echo " Destination dependency verification"
  echo "======================================"

  assignments="$(classroom_query \
    "SELECT COUNT(*) FROM public.material_reference;")" \
    || return 1

  projections="$(classroom_query \
    "SELECT COUNT(*) FROM public.material_details;")" \
    || return 1

  echo
  echo "Existing classroom assignments: $assignments"
  echo "Existing material projections:  $projections"

  if [[ "$assignments" != "0" || "$projections" != "0" ]]; then
    echo
    echo "ERROR: Destination contains existing material dependencies." >&2
    echo "Catalogue replacement could invalidate classroom data." >&2
    echo "Restoration is not permitted." >&2
    return 1
  fi

  echo
  echo "Destination dependency verification passed."
}
