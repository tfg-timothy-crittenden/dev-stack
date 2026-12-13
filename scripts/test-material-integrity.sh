#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-integrity.sh"

load_database_config
load_minio_config

verify_asset_integrity "$DB_NAME" "$MINIO_BUCKET"