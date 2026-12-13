#!/usr/bin/env bash

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/material-common.sh"
source "$SCRIPT_DIR/material-dependencies.sh"

verify_destination_dependencies