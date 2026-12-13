#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-cdc.sh"

load_database_config

echo "Checking connector health..."
cdc_wait_for_state RUNNING

echo "Checking replication slot..."
cdc_wait_for_slot active

echo "All CDC health checks passed."