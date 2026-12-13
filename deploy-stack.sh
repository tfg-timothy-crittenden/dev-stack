#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")"

ENV_FILE=".env.prod"
STACK_FILE="docker-stack.prod.yml"
BOOTSTRAP_FILE="docker-stack.bootstrap.yml"
STACK_NAME="tfg-prod"

VALIDATE_ONLY=false
BOOTSTRAP=false

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

for arg in "$@"; do
  case "$arg" in
    --validate)
      VALIDATE_ONLY=true
      ;;
    --bootstrap)
      BOOTSTRAP=true
      ;;
    --help|-h)
      echo "Usage: $0 [--validate] [--bootstrap]"
      exit 0
      ;;
    *)
      fail "Unknown argument: $arg"
      ;;
  esac
done

echo "Checking deployment files..."

[[ -f "$ENV_FILE" ]] || fail "$ENV_FILE not found"
[[ -f "$STACK_FILE" ]] || fail "$STACK_FILE not found"
[[ -r Caddyfile ]] || fail "Caddyfile not found"
[[ -r nginx/frontend.conf ]] || fail "Frontend Nginx configuration not found"

echo "Checking Docker Swarm..."

command -v docker >/dev/null || fail "Docker is not installed"

[[ "$(docker info --format '{{.Swarm.LocalNodeState}}')" == "active" ]] \
  || fail "Docker Swarm is not active"

[[ "$(docker info --format '{{.Swarm.ControlAvailable}}')" == "true" ]] \
  || fail "This script must run on a Swarm manager"

echo "Loading environment variables..."

set -a
source "$ENV_FILE"
set +a

required_vars=(
  APP_JWT_SECRET
  APP_MAIL_FROM
  APP_TOKENS_HMAC_SECRET
  CLASSROOM_DB_PASSWORD
  CLASSROOM_DB_USER
  CORS_ALLOWED_ORIGINS
  FRONTEND_INVITATION_URL
  FRONTEND_VERIFY_EMAIL_URL
  INTERNAL_API_KEY
  MATERIAL_DB_PASSWORD
  MATERIAL_DB_USER
  MINIO_PUBLIC_URL
  MINIO_ROOT_PASSWORD
  MINIO_ROOT_USER
  USER_DB_PASSWORD
  USER_DB_USER
)

echo "Checking required environment variables..."

for var in "${required_vars[@]}"; do
  [[ -n "${!var:-}" ]] \
    || fail "Required variable $var is missing or empty"
done

[[ "$FRONTEND_VERIFY_EMAIL_URL" == *'{token}'* ]] \
  || fail "Email verification URL must contain {token}"

required_volumes=(
  tfg-prod-v2_user-db-data
  tfg-prod-v2_material-db-data
  tfg-prod-v2_classroom-db-data
  tfg-prod-v2_minio-data
  tfg-prod_caddy-data
  tfg-prod_caddy-config
  tfg-prod-v2_kafka-data
  tfg-prod-v2_zookeeper-data
  tfg-prod-v2_zookeeper-log
)

echo "Checking external volumes..."

for volume in "${required_volumes[@]}"; do
  docker volume inspect "$volume" >/dev/null 2>&1 \
    || fail "Required volume $volume does not exist on this node"

  echo "  OK: $volume"
done

stack_args=(-c "$STACK_FILE")

if [[ "$BOOTSTRAP" == true ]]; then
  [[ -f "$BOOTSTRAP_FILE" ]] \
    || fail "$BOOTSTRAP_FILE not found"

  stack_args+=(-c "$BOOTSTRAP_FILE")

  echo "Deployment mode: bootstrap"
else
  echo "Deployment mode: full production"
fi

echo "Validating stack configuration..."

docker stack config "${stack_args[@]}" >/dev/null

echo "Stack configuration valid."

if [[ "$VALIDATE_ONLY" == true ]]; then
  echo "Validation complete. No services modified."
  exit 0
fi

if [[ "$BOOTSTRAP" == true ]]; then
  echo "WARNING: Bootstrap mode stops application services."
  echo "Use only for initialisation or planned migration."

  read -r -p "Type BOOTSTRAP to continue: " confirmation

  [[ "$confirmation" == "BOOTSTRAP" ]] \
    || fail "Bootstrap cancelled"
fi

echo "Deploying $STACK_NAME..."

docker stack deploy \
  --with-registry-auth \
  "${stack_args[@]}" \
  "$STACK_NAME"

echo
echo "Stack deployment submitted."
docker stack services "$STACK_NAME"
