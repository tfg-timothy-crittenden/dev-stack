#!/usr/bin/env python3
"""Maintainer-only: package the verified local evaluation bundle."""

import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT.parent / 'TFG-RC6.zip'
SOURCES = ('user-service', 'classroom-service', 'material-service',
           'gateway', 'eureka', 'tfg-frontend')
CATALOGUE = 'backups/material/2026-12-11_123226'
FILES = (
    'README.md', 'SOURCE_REVISIONS.md', 'docker-compose.yml',
    'docs/INSTALACION_LOCAL.md', 'nginx/frontend.conf', 'prometheus.yml',
    'submission-init/Dockerfile', 'submission-init/bootstrap.py',
    'submission-init/seed-demo-users.sql',
    'scripts/register-debezium-connectors.sh',
    'scripts/verify-material-assets.py', 'scripts/seed-demo-materials.sh',
    'debezium/user-outbox-connector.json',
    'debezium/classroom-outbox-connector.json',
    'debezium/material-outbox-connector.json',
)
DIRECTORIES = (
    *(f'sources/{name}' for name in SOURCES), CATALOGUE,
    'observability/grafana/provisioning', 'observability/grafana/dashboards',
    'observability/tempo', 'observability/alloy', 'system-tests',
)
EXCLUDED_DIRS = {'.git', 'node_modules', 'target', 'dist', 'coverage',
                 '.idea', '.vscode', '__pycache__'}
SENSITIVE_NAMES = {'githubkey.txt', 'basic_auth.txt', 'mailpit_basic_auth.txt',
                   'id_rsa', 'id_ed25519', 'credentials.json'}
SENSITIVE_SUFFIXES = {'.pem', '.key', '.p12', '.pfx', '.jks'}


def fail(message):
    sys.exit(message)


def checked(path):
    if path.is_symlink():
        fail(f'Inspect symlink before packaging: {path.relative_to(ROOT)}')
    return path


def potential_secret(path):
    # This tracked Vite file is public routing configuration, not credentials.
    if path.relative_to(ROOT).as_posix() == 'sources/tfg-frontend/.env':
        expected = ["VITE_AUTH_API_URL=/users/api/auth","VITE_CLASSROOMS_API_URL=/classrooms/api/classrooms","VITE_USERS_API_URL=/users/api/users","VITE_TOEFL_SPEAKING_API_URL=/materials/api/toefl-speaking","VITE_STORAGE_API_URL=/materials/api/storage"]
        actual = [line.strip() for line in path.read_text(encoding='utf-8').splitlines()
                  if line.strip() and not line.lstrip().startswith('#')]
        return sorted(actual) != sorted(expected)
    name = path.name.lower()
    return (name in SENSITIVE_NAMES or path.suffix.lower() in SENSITIVE_SUFFIXES
            or (name.startswith('.env') and not name.endswith(('.example', '.sample', '.template'))))


def collect():
    paths = []
    for filename in FILES:
        file = checked(ROOT / filename)
        if not file.is_file():
            fail(f'Required file missing: {filename}')
        paths.append(file)

    for dirname in DIRECTORIES:
        directory = checked(ROOT / dirname)
        if not directory.is_dir():
            fail(f'Required directory missing: {dirname}')
        for path in directory.rglob('*'):
            relative = path.relative_to(directory)
            # Never filter the catalogue's object keys by build directory names.
            if dirname != CATALOGUE and any(part in EXCLUDED_DIRS for part in relative.parts):
                continue
            checked(path)
            if not path.is_file():
                continue
            if dirname != CATALOGUE and potential_secret(path):
                fail(f'Potential secret/configuration file; inspect before packaging: {path.relative_to(ROOT)}')
            paths.append(path)

    for source in SOURCES:
        if not (ROOT / 'sources' / source / 'Dockerfile').is_file():
            fail(f'Source Dockerfile missing: {source}')
    if (ROOT / 'sources/tfg-frontend/public/audio').exists():
        fail('Legacy audio still present; use the tested source bundle without it.')
    backup = ROOT / CATALOGUE
    for marker in ('BACKUP_COMPLETE', 'BACKUP_VERIFIED', 'BACKUP_MODE', 'material-db.dump'):
        if not (backup / marker).is_file():
            fail(f'Catalogue file missing: {marker}')
    if (backup / 'BACKUP_MODE').read_text().strip() != 'catalogue-only':
        fail('Only the verified catalogue-only backup may be packaged.')
    if not (backup / 'minio/toefl').is_dir():
        fail('MinIO catalogue assets missing.')

    return sorted(set(paths))


def main():
    if OUTPUT.exists():
        fail(f'Output already exists; move it before packaging: {OUTPUT}')
    paths = collect()
    # Use the known, tracked demonstration configuration, never the local .env.dev.
    env = (ROOT / '.env.dev.example').read_bytes()
    expected_env = {'MINIO_ROOT_USER=tfg_local', 'MINIO_ROOT_PASSWORD=tfg_local_password',
                    'MINIO_BUCKET=toefl'}
    actual_env = {line.strip() for line in env.decode('utf-8').splitlines()
                  if line.strip() and not line.lstrip().startswith('#')}
    if actual_env != expected_env:
        fail('Evaluation environment template changed; inspect it before packaging.')

    created = False
    try:
        with ZipFile(OUTPUT, 'x', compression=ZIP_DEFLATED, compresslevel=6) as archive:
            created = True
            archive.writestr('TFG/.env', env)
            for path in paths:
                archive.write(path, 'TFG/' + path.relative_to(ROOT).as_posix())
        with ZipFile(OUTPUT) as archive:
            if archive.testzip() is not None:
                fail('ZIP integrity check failed.')
            print(f'Archive entries: {len(archive.infolist())}')
    except BaseException:
        if created:
            OUTPUT.unlink(missing_ok=True)
        raise
    print(f'Created and verified: {OUTPUT}')
    print(f'ZIP size: {OUTPUT.stat().st_size / (1024 * 1024):.2f} MiB')


if __name__ == '__main__':
    main()
