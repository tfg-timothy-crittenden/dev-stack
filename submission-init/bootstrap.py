"""One-shot initialisation for the local TFG submission Compose stack."""

import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

STATE = Path('/state')
BACKUP = Path('/catalogue')
BUCKET = os.environ.get('MINIO_BUCKET', 'toefl')
CONNECT = 'http://kafka-connect:8083'
GATEWAY = 'http://gateway:8080'
EUREKA = 'http://eureka:8761'
DATABASES = ('user', 'classroom', 'material')
CONNECTORS = tuple(f'{name}-outbox-connector' for name in DATABASES)


def fail(message):
    raise RuntimeError(message)


def run(*args, capture=False, **kwargs):
    return subprocess.run(args, check=True, text=True,
                          stdout=subprocess.PIPE if capture else None,
                          **kwargs).stdout


def db_args(name):
    return ('-h', f'{name}-db', '-p', '5432', '-U', 'myuser',
            '-d', f'{name}_db')


def query(name, sql):
    return run('psql', '-X', '-A', '-t', '-v', 'ON_ERROR_STOP=1',
               *db_args(name), '-c', sql, capture=True).strip()


def mc(*args, capture=False):
    return run('mc', *args, capture=capture)


def json_lines(value):
    return [json.loads(line) for line in value.splitlines() if line.strip()]


def get_json(url):
    with urlopen(Request(url, headers={'Accept': 'application/json'}),
                 timeout=5) as response:
        return json.load(response)


def wait_for(label, predicate, timeout=240):
    print(f'Waiting for {label}...', flush=True)
    deadline = time.monotonic() + timeout
    error = None
    while time.monotonic() < deadline:
        try:
            if predicate():
                print(f'{label}: ready', flush=True)
                return
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
            error = exc
        time.sleep(3)
    fail(f'{label} did not become ready. Last error: {error}')


def wait_connect():
    wait_for('Kafka Connect', lambda: isinstance(get_json(f'{CONNECT}/connectors'), list))


def wait_connectors():
    for name in CONNECTORS:
        def healthy():
            status = get_json(f'{CONNECT}/connectors/{name}/status')
            tasks = status.get('tasks', [])
            return (status.get('connector', {}).get('state') == 'RUNNING'
                    and bool(tasks)
                    and all(task.get('state') == 'RUNNING' for task in tasks))
        wait_for(name, healthy)


def wait_health(service, port):
    wait_for(service, lambda: get_json(f'http://{service}:{port}/actuator/health').get('status') == 'UP')


def wait_eureka(application):
    def registered():
        instances = get_json(f'{EUREKA}/eureka/apps/{application}').get('application', {}).get('instance', [])
        if isinstance(instances, dict):
            instances = [instances]
        return any(instance.get('status') == 'UP' for instance in instances)
    wait_for(f'Eureka registration: {application}', registered)


def completed(stage):
    return (STATE / f'{stage}.complete').is_file()


def mark_complete(stage):
    STATE.mkdir(parents=True, exist_ok=True)
    temporary = STATE / f'{stage}.tmp'
    temporary.write_text('complete\n', encoding='utf-8')
    temporary.replace(STATE / f'{stage}.complete')
    print(f'{stage} initialisation complete', flush=True)


def require_empty_outboxes():
    for database, table in (('user', 'outbox_event'),
                            ('classroom', 'integration_outbox'),
                            ('material', 'outbox_event')):
        if query(database, f'SELECT count(*) FROM public.{table}') != '0':
            fail(f'{database} outbox is not empty; refusing initial CDC registration.')


def require_fresh_database(name):
    if query(name, "SELECT count(*) FROM information_schema.tables WHERE table_schema NOT IN ('pg_catalog', 'information_schema')") != '0':
        fail(f'{name}_db is not empty; refusing to overwrite it.')
    if query(name, 'SELECT count(*) FROM pg_replication_slots WHERE database = current_database()') != '0':
        fail(f'{name}_db already has replication slots.')


def validate_assets():
    with tempfile.TemporaryDirectory() as workdir:
        db_metadata = Path(workdir) / 'database.json'
        objects = Path(workdir) / 'minio.json'
        db_metadata.write_text(query('material', """
            SELECT json_build_object('id', id, 'key', storage_key,
                                     'size', file_size_bytes, 'kind', kind)
            FROM public.material_asset ORDER BY id
        """) + '\n', encoding='utf-8')
        objects.write_text(mc('ls', '--recursive', '--json', f'local/{BUCKET}',
                              capture=True), encoding='utf-8')
        run('python3', '/workspace/scripts/verify-material-assets.py',
            str(db_metadata), str(objects))


def catalogue():
    for name in DATABASES:
        wait_for(f'{name}_db TCP connection', lambda: query(name, 'SELECT 1') == '1')
    # Existing installations are never restored again. Check core objects exist.
    if completed('catalogue'):
        if query('material', "SELECT to_regclass('public.material') IS NOT NULL") != 't':
            fail('Catalogue marker exists but the material database is missing.')
        mc('ls', f'local/{BUCKET}', capture=True)
        print('Catalogue already initialised; preserving existing data.')
        return

    for marker in ('BACKUP_COMPLETE', 'BACKUP_VERIFIED', 'BACKUP_MODE'):
        if not (BACKUP / marker).is_file():
            fail(f'Catalogue backup marker missing: {marker}')
    if (BACKUP / 'BACKUP_MODE').read_text().strip() != 'catalogue-only':
        fail('Only the verified catalogue-only backup may be imported.')
    archive = BACKUP / 'material-db.dump'
    source = BACKUP / 'minio' / BUCKET
    if not archive.is_file() or archive.stat().st_size == 0 or not source.is_dir():
        fail('Catalogue archive or MinIO objects are missing.')

    wait_connect()
    if get_json(f'{CONNECT}/connectors') != []:
        fail('Existing CDC connectors detected; refusing initial catalogue import.')
    for name in DATABASES:
        require_fresh_database(name)
    run('pg_restore', '-l', str(archive), capture=True)

    buckets = json_lines(mc('ls', '--json', 'local', capture=True))
    if any(item.get('status') != 'success' for item in buckets):
        fail('MinIO listing failed.')
    if any(item.get('key', '').rstrip('/') == BUCKET for item in buckets):
        if mc('ls', '--recursive', '--json', f'local/{BUCKET}', capture=True).strip():
            fail('Destination MinIO bucket is not empty.')

    print('Restoring PostgreSQL catalogue...', flush=True)
    run('pg_restore', '--exit-on-error', '--single-transaction', '--no-owner',
        '--no-privileges', *db_args('material'), str(archive))
    if query('material', 'SELECT count(*) FROM public.outbox_event') != '0':
        fail('Imported catalogue contains historical outbox events.')

    print('Restoring MinIO objects...', flush=True)
    mc('mb', '--ignore-existing', f'local/{BUCKET}')
    mc('mirror', str(source), f'local/{BUCKET}')
    validate_assets()
    mark_complete('catalogue')


def cdc():
    wait_health('user-service', 8082)
    wait_health('classroom-service', 8082)
    wait_connect()
    if completed('cdc'):
        wait_connectors()
        print('CDC and demo users already initialised; preserving existing data.')
        return
    require_empty_outboxes()
    # Existing connector configuration templates and registration checks.
    run('bash', '/workspace/scripts/register-debezium-connectors.sh', 'dev',
        env={**os.environ, 'CONNECT_URL': CONNECT})
    wait_connectors()
    run('psql', '-X', '-v', 'ON_ERROR_STOP=1', *db_args('user'),
        '-f', '/opt/submission-init/seed-demo-users.sql')
    if query('user', 'SELECT id || chr(58) || username FROM users ORDER BY id') != '1:jsmith\n2:mdoe\n3:rjohnson':
        fail('Demonstration user IDs do not match classroom seed data.')
    mark_complete('cdc')


def material_route_available():
    try:
        with urlopen(f'{GATEWAY}/materials/api/toefl-speaking/sections-summaries', timeout=5):
            return False
    except HTTPError as exc:
        return exc.code == 401


def assignments():
    for service, port in (('user-service', 8082), ('classroom-service', 8082),
                          ('material-service', 8082), ('gateway', 8080)):
        wait_health(service, port)
    for name in ('USER-SERVICE', 'CLASSROOM-SERVICE', 'MATERIAL-SERVICE', 'TFG-GATEWAY'):
        wait_eureka(name)
    wait_for('material routing through gateway', material_route_available)
    wait_connectors()
    if completed('assignments'):
        print('Demonstration assignments already initialised; preserving existing data.')
        return
    run('bash', '/workspace/scripts/seed-demo-materials.sh',
        env={**os.environ, 'BASE_URL': GATEWAY})
    wait_for('demonstration material projections', lambda: query('classroom', """
        SELECT COUNT(*) FROM material_reference mr
        LEFT JOIN material_details md ON mr.material_id = md.material_id
        WHERE md.material_id IS NULL
    """) == '0')
    mark_complete('assignments')


if __name__ == '__main__':
    stages = {'catalogue': catalogue, 'cdc': cdc, 'assignments': assignments}
    if len(sys.argv) != 2 or sys.argv[1] not in stages:
        sys.exit('Usage: bootstrap.py catalogue|cdc|assignments')
    try:
        stages[sys.argv[1]]()
    except Exception as exc:
        print(f'Initialisation failed: {exc}', file=sys.stderr, flush=True)
        print('Existing data will not be automatically removed. Inspect logs before retrying.',
              file=sys.stderr, flush=True)
        sys.exit(1)
