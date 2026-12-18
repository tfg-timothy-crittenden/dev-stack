#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

VERSION="v1.0.0-rc.1"
REPOSITORY="tfg-timothy-crittenden/dev-stack"
BACKUP_NAME="2026-12-11_123226"

ARCHIVE="tfg-catalogue-${VERSION}.tar.gz"
BASE_URL="https://github.com/${REPOSITORY}/releases/download/${VERSION}"

DEST="backups/material"
TARGET="${DEST}/${BACKUP_NAME}"

if [[ -e "$TARGET" ]]; then
    echo "ERROR: Catalogue directory already exists: $TARGET"
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading evaluation catalogue..."

curl -fL --retry 3 \
    "${BASE_URL}/${ARCHIVE}" \
    -o "${TMP_DIR}/${ARCHIVE}"

curl -fL --retry 3 \
    "${BASE_URL}/${ARCHIVE}.sha256" \
    -o "${TMP_DIR}/${ARCHIVE}.sha256"

echo "Verifying archive checksum..."

(
    cd "$TMP_DIR"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -c "${ARCHIVE}.sha256"
    else
        shasum -a 256 -c "${ARCHIVE}.sha256"
    fi
)

echo "Extracting catalogue..."

tar -xzf "${TMP_DIR}/${ARCHIVE}" -C "$TMP_DIR"

for file in BACKUP_COMPLETE BACKUP_VERIFIED BACKUP_MODE material-db.dump; do
    [[ -f "${TMP_DIR}/${BACKUP_NAME}/${file}" ]] || {
        echo "ERROR: Missing catalogue file: $file"
        exit 1
    }
done

mkdir -p "$DEST"
mv "${TMP_DIR}/${BACKUP_NAME}" "$TARGET"

echo
echo "Catalogue downloaded and verified successfully."
echo "Location: $TARGET"
echo
echo "To initialise the application:"
echo "bash deploy-local.sh --init $TARGET"
