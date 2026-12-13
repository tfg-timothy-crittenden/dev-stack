#!/usr/bin/env bash

set -euo pipefail

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <manager-node> <worker-node>"
  exit 1
fi

MANAGER_NODE="$1"
WORKER_NODE="$2"

echo "Checking Docker Swarm..."

[[ "$(docker info --format '{{.Swarm.ControlAvailable}}')" == "true" ]] \
  || fail "Run this script on a Swarm manager"

MANAGER_ID=$(docker node inspect "$MANAGER_NODE" \
  --format '{{.ID}}')

WORKER_ID=$(docker node inspect "$WORKER_NODE" \
  --format '{{.ID}}')

LOCAL_ID=$(docker info --format '{{.Swarm.NodeID}}')

[[ "$MANAGER_ID" == "$LOCAL_ID" ]] \
  || fail "Run this script on the designated stateful manager"

[[ "$MANAGER_ID" != "$WORKER_ID" ]] \
  || fail "Manager and worker must be different nodes"

[[ "$(docker node inspect "$MANAGER_ID" \
  --format '{{.Spec.Role}}')" == "manager" ]] \
  || fail "Designated manager has incorrect role"

[[ "$(docker node inspect "$WORKER_ID" \
  --format '{{.Spec.Role}}')" == "worker" ]] \
  || fail "Designated worker has incorrect role"

for node in "$MANAGER_ID" "$WORKER_ID"; do
  [[ "$(docker node inspect "$node" \
    --format '{{.Status.State}}')" == "ready" ]] \
    || fail "Node $node is not ready"

  [[ "$(docker node inspect "$node" \
    --format '{{.Spec.Availability}}')" == "active" ]] \
    || fail "Node $node is not active"
done

echo "Checking node placement labels..."

for node in $(docker node ls -q); do
  stateful=$(docker node inspect "$node" \
    --format '{{index .Spec.Labels "stateful"}}')

  stateless=$(docker node inspect "$node" \
    --format '{{index .Spec.Labels "stateless"}}')

  if [[ "$stateful" == "true" && "$node" != "$MANAGER_ID" ]]; then
    fail "Unexpected stateful label on node $node"
  fi

  if [[ "$stateless" == "true" && "$node" != "$WORKER_ID" ]]; then
    fail "Unexpected stateless label on node $node"
  fi
done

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

missing_volumes=()

for volume in "${required_volumes[@]}"; do
  if docker volume inspect "$volume" >/dev/null 2>&1; then
    echo "  Existing volume: $volume"
  else
    missing_volumes+=("$volume")
    echo "  Missing volume: $volume"
  fi
done

if (( ${#missing_volumes[@]} > 0 )); then
  echo "WARNING: Missing volumes will be created EMPTY."
  echo "Do not proceed if existing production data is expected."

  read -r -p "Type CREATE to continue: " confirmation

  [[ "$confirmation" == "CREATE" ]] \
    || fail "Provisioning cancelled"
fi

echo "Configuring node labels..."

if [[ "$(docker node inspect "$MANAGER_ID" \
  --format '{{index .Spec.Labels "stateful"}}')" != "true" ]]; then
  docker node update --label-add stateful=true "$MANAGER_ID"
fi

if [[ "$(docker node inspect "$WORKER_ID" \
  --format '{{index .Spec.Labels "stateless"}}')" != "true" ]]; then
  docker node update --label-add stateless=true "$WORKER_ID"
fi

echo "Provisioning missing persistent volumes..."

for volume in "${missing_volumes[@]}"; do
  docker volume create "$volume"
done

echo
echo "Infrastructure provisioning complete."
echo "Existing volumes preserved."
echo "No application deployment performed."
