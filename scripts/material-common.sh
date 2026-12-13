
#!/usr/bin/env bash

# Resolve project paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"

cd "$PROJECT_ROOT"

# Environment selection
export COMPOSE_ENV_FILES="${COMPOSE_ENV_FILES:-.env.dev}"
export COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"

# Backup configuration
BACKUP_ROOT="${BACKUP_ROOT:-./backups/material}"

mkdir -p "$BACKUP_ROOT"

# Resolve and export the absolute backup path
BACKUP_ROOT="$(cd "$BACKUP_ROOT" && pwd -P)"
export BACKUP_ROOT

# Compose service names
DB_SERVICE="material-db"
MATERIAL_SERVICE="material-service"
MINIO_CLIENT_SERVICE="minio-client"

# PostgreSQL configuration
load_database_config() {
  DB_USER="$(docker compose exec -T "$DB_SERVICE" printenv POSTGRES_USER)"
  DB_NAME="$(docker compose exec -T "$DB_SERVICE" printenv POSTGRES_DB)"

  if [[ -z "$DB_USER" || -z "$DB_NAME" ]]; then
    echo "ERROR: Invalid database configuration." >&2
    return 1
  fi

  case "$DB_NAME" in
    postgres|template0|template1)
      echo "ERROR: PostgreSQL system database is not a valid target." >&2
      return 1
      ;;
  esac
}

# MinIO configuration
load_minio_config() {
  MINIO_BUCKET="$(docker compose run --rm -T --no-deps \
    --entrypoint printenv "$MINIO_CLIENT_SERVICE" MINIO_BUCKET)"

  if [[ -z "$MINIO_BUCKET" ]]; then
    echo "ERROR: Invalid MinIO bucket configuration." >&2
    return 1
  fi
}

# Compose-managed MinIO client
mc() {
  docker compose run --rm -T --no-deps "$MINIO_CLIENT_SERVICE" "$@"
}
