
#!/usr/bin/env bash

# Requires material-common.sh to be sourced first.

verify_asset_integrity() (
  set -euo pipefail

  local database="$1"
  local bucket="$2"
  local work_dir

  work_dir="$(mktemp -d)"

  trap 'rm -rf "$work_dir"' EXIT

  echo
  echo "======================================"
  echo " Material asset integrity verification"
  echo "======================================"
  echo
  echo "Database: $database"
  echo "Bucket:   $bucket"
  echo

  echo "Retrieving PostgreSQL asset metadata..."

  docker compose exec -T "$DB_SERVICE" \
    psql \
    -X \
    -A \
    -t \
    -v ON_ERROR_STOP=1 \
    -U "$DB_USER" \
    -d "$database" \
    -c "
      SELECT json_build_object(
        'id', id,
        'key', storage_key,
        'size', file_size_bytes,
        'kind', kind
      )
      FROM public.material_asset
      ORDER BY id;
    " > "$work_dir/database.json"

  echo "Retrieving MinIO object metadata..."

  mc ls --recursive --json "local/$bucket" \
    > "$work_dir/minio.json"

  echo "Comparing database references with stored objects..."

  python3 "$SCRIPT_DIR/verify-material-assets.py" "$work_dir/database.json" "$work_dir/minio.json"
)
