#!/usr/bin/env bash

# After 'make down': ask AWS (not Terraform state) whether anything tagged Cluster=$KLAB_CLUSTER is still alive. Exits 1 and prints the IDs if so.

set -euo pipefail

cluster=${KLAB_CLUSTER:-klab}
tag="Name=tag:Cluster,Values=$cluster"
found=0

# check LABEL COMMAND...: COMMAND prints IDs (whitespace-separated) or nothing.
check() {
  local label=$1 ids
  shift
  ids=$("$@")
  if [[ -n "$ids" && "$ids" != "None" ]]; then
    printf 'LEFTOVER %-12s %s\n' "$label" "$ids" >&2
    found=1
  fi
}

check instances aws ec2 describe-instances --filters "$tag" \
  "Name=instance-state-name,Values=pending,running,shutting-down,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text
check volumes aws ec2 describe-volumes --filters "$tag" \
  --query 'Volumes[].VolumeId' --output text
check addresses aws ec2 describe-addresses --filters "$tag" \
  --query 'Addresses[].AllocationId' --output text
check nat-gateways aws ec2 describe-nat-gateways --filter "$tag" "Name=state,Values=pending,available" \
  --query 'NatGateways[].NatGatewayId' --output text
check vpcs aws ec2 describe-vpcs --filters "$tag" \
  --query 'Vpcs[].VpcId' --output text

if ((found)); then
  echo "Cluster $cluster left resources behind. Delete them, or run 'make down' again." >&2
  exit 1
fi
echo "No leftovers for cluster $cluster."