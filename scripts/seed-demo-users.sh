#!/usr/bin/env bash

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$PROJECT_ROOT"

export COMPOSE_FILE=docker-compose.yml
export COMPOSE_ENV_FILES=.env.dev

echo "Initialising local demonstration users..."

docker compose exec -T user-db \
  psql -v ON_ERROR_STOP=1 -U myuser -d user_db <<'SQL'

BEGIN;

INSERT INTO users (
    username, name, surname, email,
    password_hash, verified
)
VALUES
(
    'jsmith', 'John', 'Smith',
    'john.smith@example.com',
    '$2a$12$FO7NUwkIDboYS53fl5yZzO8.3A6cHxdBmuqvlwJ56MdY97GI8IPhe',
    TRUE
),
(
    'mdoe', 'Mary', 'Doe',
    'mary.doe@example.com',
    '$2a$12$FO7NUwkIDboYS53fl5yZzO8.3A6cHxdBmuqvlwJ56MdY97GI8IPhe',
    TRUE
),
(
    'rjohnson', 'Robert', 'Johnson',
    'robert.johnson@example.com',
    '$2a$12$FO7NUwkIDboYS53fl5yZzO8.3A6cHxdBmuqvlwJ56MdY97GI8IPhe',
    TRUE
)
ON CONFLICT (email) DO NOTHING;

INSERT INTO user_roles (user_id, role)
SELECT u.id, r.role
FROM users u
JOIN (
    VALUES
        ('john.smith@example.com', 'STUDENT'),
        ('mary.doe@example.com', 'TEACHER'),
        ('robert.johnson@example.com', 'ADMIN'),
        ('robert.johnson@example.com', 'TEACHER')
) AS r(email, role)
ON u.email = r.email
ON CONFLICT (user_id, role) DO NOTHING;

COMMIT;

SELECT u.username, u.verified,
       string_agg(ur.role, ', ' ORDER BY ur.role) AS roles
FROM users u
JOIN user_roles ur ON ur.user_id = u.id
WHERE u.email IN (
    'john.smith@example.com',
    'mary.doe@example.com',
    'robert.johnson@example.com'
)
GROUP BY u.id, u.username, u.verified
ORDER BY u.username;

SQL

echo "Demonstration users initialised."
