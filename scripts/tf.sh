#!/usr/bin/env bash
# One entry point for every Terraform run, in CI and on a laptop.
#
#   scripts/tf.sh plan   <stack>   read-only plan + policy check (pull requests)
#   scripts/tf.sh apply  <stack>   locked plan + policy check + apply + state copy
#
# CI only executes this script, so the same steps can run from a laptop when
# the pipeline is down. A laptop apply needs BREAK_GLASS_REASON and a
# short-lived token for the apply identity (docs/runbook-break-glass.md).
#
# Needs: terraform, conftest, curl, jq, sha256sum.
# Env:   GOOGLE_OAUTH_ACCESS_TOKEN  short-lived token (CI: from OIDC; laptop: impersonation)
#        PROJECT_ID, STATE_BUCKET, RECORDS_BUCKET
#        ALLOW_DESTROY=true          set only when the PR carries the allow-destroy label
#        RUN_CONTEXT=ci|laptop       default laptop
set -euo pipefail

MODE=${1:?usage: tf.sh plan|apply <stack>}
STACK=${2:?usage: tf.sh plan|apply <stack>}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DIR="$ROOT/$STACK"
RUN_CONTEXT=${RUN_CONTEXT:-laptop}
ALLOW_DESTROY=${ALLOW_DESTROY:-false}
: "${GOOGLE_OAUTH_ACCESS_TOKEN:?no token: CI gets one from OIDC, a laptop from impersonation}"
: "${PROJECT_ID:?}" "${STATE_BUCKET:?}" "${RECORDS_BUCKET:?}"
export GOOGLE_OAUTH_ACCESS_TOKEN TF_IN_AUTOMATION=1 TF_INPUT=0
export TF_VAR_project_id="$PROJECT_ID"

log() { printf '[tf.sh %s %s] %s\n' "$MODE" "$STACK" "$*" >&2; }

if [[ "$MODE" == apply && "$RUN_CONTEXT" == laptop && -z "${BREAK_GLASS_REASON:-}" ]]; then
  log "refusing: a laptop apply needs BREAK_GLASS_REASON (docs/runbook-break-glass.md)"
  exit 2
fi

cd "$DIR"
terraform init -reconfigure -backend-config="bucket=$STATE_BUCKET" >/dev/null
terraform fmt -check -recursive
terraform validate -no-color >/dev/null

LOCK=true
[[ "$MODE" == plan ]] && LOCK=false # the plan identity cannot write the lock object

set +e
terraform plan -lock="$LOCK" -detailed-exitcode -no-color -out=tfplan >plan.txt
PLAN_RC=$?
set -e
[[ $PLAN_RC -eq 1 ]] && { cat plan.txt; exit 1; }
terraform show -json tfplan >plan.json
grep -E '^(Plan:|No changes\.)' plan.txt || true

# Policy runs on the plan, before anything changes. Same rules in CI and on a laptop.
mkdir -p .policy-data
jq -n --argjson d "$ALLOW_DESTROY" '{run: {allow_destroy: $d}}' >.policy-data/run.json
conftest test plan.json --policy "$ROOT/policy" --data .policy-data --no-color --all-namespaces

[[ "$MODE" == plan ]] && exit 0

PLAN_SHA=$(sha256sum tfplan | cut -d' ' -f1)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
put() { # put <object-name> <file>: write to the records bucket (create-only access)
  curl -sf -X POST -H "Authorization: Bearer $GOOGLE_OAUTH_ACCESS_TOKEN" \
    -H "Content-Type: application/octet-stream" --data-binary @"$2" \
    "https://storage.googleapis.com/upload/storage/v1/b/$RECORDS_BUCKET/o?uploadType=media&name=$1" >/dev/null
}

# The record is written before the apply: an apply that dies halfway still has one.
jq -n --arg stack "$STACK" --arg ctx "$RUN_CONTEXT" --arg who "${GITHUB_ACTOR:-$(whoami)}" \
  --arg run "${GITHUB_RUN_ID:-}" --arg sha "${GITHUB_SHA:-$(git rev-parse HEAD 2>/dev/null || true)}" \
  --arg reason "${BREAK_GLASS_REASON:-}" --arg plan "$PLAN_SHA" --arg at "$STAMP" \
  --arg summary "$(grep -E '^(Plan:|No changes\.)' plan.txt || true)" \
  '{at:$at, stack:$stack, context:$ctx, actor:$who, run:$run, commit:$sha, reason:$reason, plan_sha256:$plan, summary:$summary}' >record.json
put "applies/$STACK/$STAMP-$RUN_CONTEXT.json" record.json
log "record written: applies/$STACK/$STAMP-$RUN_CONTEXT.json"

if [[ $PLAN_RC -eq 0 ]]; then
  log "no changes, nothing to apply"
else
  terraform apply -no-color tfplan # applies exactly the plan that passed policy
fi

# A copy of state somewhere the pipeline provider does not control.
terraform state pull >state-copy.json
put "state-copies/$STACK/$STAMP.tfstate" state-copy.json
rm -f state-copy.json
log "state copy written: state-copies/$STACK/$STAMP.tfstate"
