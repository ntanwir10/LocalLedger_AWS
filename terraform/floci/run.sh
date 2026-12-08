#!/usr/bin/env bash
# Plan or apply the bootstrap and platform roots against a local Floci emulator.
# Usage: bash terraform/floci/run.sh [plan|up]
set -euo pipefail

cmd="${1:-plan}"
case "$cmd" in plan | up) ;; *) echo "Usage: $0 [plan|up]" >&2; exit 2 ;; esac

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
endpoint="http://localhost:4566"

# Fake credentials only, and hide real profiles so nothing can reach a real AWS account.
unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SESSION_TOKEN
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
export AWS_ENDPOINT_URL="$endpoint" TF_IN_AUTOMATION=true

# The health URL works whether Floci was started by the floci CLI or by docker run (CI).
if ! curl -fsS --max-time 5 "$endpoint/_floci/health" >/dev/null; then
  echo "Floci is not reachable at $endpoint. Start it: floci aws start --detach && floci aws wait" >&2
  exit 1
fi

cleanup() { rm -f "$repo/terraform/floci_override.tf" "$repo/terraform/bootstrap/floci_override.tf"; }
trap cleanup EXIT

common=(-input=false -var environment=dev -var aws_region=us-east-1 -var aws_account_id=000000000000)
bootstrap=(
  -var github_repository=ntanwir10/LocalLedger_AWS -var github_owner_id=9935007 -var github_repository_id=1475412226
  -var 'plan_policy_arns=["arn:aws:iam::aws:policy/ReadOnlyAccess"]'
  -var 'apply_policy_arns=["arn:aws:iam::aws:policy/PowerUserAccess"]'
)
# An empty local table has a complete date index, so date listing and reports can run.
platform=(-var ledger_date_index_ready=true)

run_root() {
  local dir="$repo/$1"; shift
  cp "$repo/terraform/floci/floci_override.tf" "$dir/floci_override.tf"
  # A separate data dir keeps the Floci backend apart from the CI-style .terraform directory.
  export TF_DATA_DIR="$dir/.terraform-floci"
  terraform -chdir="$dir" init -input=false -lockfile=readonly >/dev/null
  if [[ "$cmd" == up ]]; then
    terraform -chdir="$dir" apply -auto-approve "$@"
  else
    terraform -chdir="$dir" plan "$@"
  fi
}

bash "$repo/platform/package-lambdas.sh" >/dev/null
run_root terraform/bootstrap "${common[@]}" "${bootstrap[@]}"
# The platform roles need the bootstrap's permissions boundary, so the platform is planned
# meaningfully only after `up` has applied the bootstrap.
run_root terraform "${common[@]}" "${platform[@]}"
