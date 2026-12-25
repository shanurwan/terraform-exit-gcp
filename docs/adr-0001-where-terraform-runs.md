# ADR-0001: Run Terraform in GitHub Actions in our own GCP project

Status: accepted
Date: 2026-12-25

## Context

HCP Terraform was suspended on 9 December 2026 after HashiCorp found unauthorised access, and came back on 15 December with auto-apply switched off in every workspace. For six days no plan or apply could run through it. The service also held our cloud credentials in workspace variables, and our state lived only there.

We need three things the old setup did not give us:

1. A way to plan and apply when any one provider is down.
2. No long-lived cloud credential stored with a third party.
3. A copy of state we control.

## Decision

- Terraform runs in GitHub Actions: plan on every pull request, apply on merge to `main`.
- GitHub gets GCP access through Workload Identity Federation. Tokens last 15 minutes for plan and 30 for apply. No service account key exists.
- Two identities. `tf-plan` can read the project and the state, and nothing else. `tf-apply` is trusted only for jobs in the `production` environment, which allows `main` only.
- State is in a versioned GCS bucket in `europe-west2`. Every apply also writes a copy to a second bucket, where the apply identity can create objects but not delete them.
- Every plan goes through the OPA policy in `policy/` before anything changes, in CI and on a laptop.
- CI only installs tools and calls `scripts/tf.sh`. The same script is the break-glass path.

## Consequences

- PR plans run with `-lock=false`, because the plan identity cannot write the lock object. A PR plan can read state while an apply is writing it. The worst case is a stale plan comment. The apply job always makes a fresh, locked plan, so nothing is applied from a PR plan.
- We lose the HCP run UI, the run history and built-in drift detection. Drift detection is replaced by `drift.yml`. Run history is the Actions log plus the apply records in the records bucket.
- The bootstrap stack (`bootstrap/`) is applied by a person, once, from a laptop. Changes to it go through review but not through CI, because CI cannot be trusted to change its own access.
- GitHub is now the single provider in the normal path. If GitHub is down we use the break-glass runbook, not a second CI system.

## What would make this wrong

- If the team needs a policy that depends on cost estimates or on approvals from outside engineering, a dedicated tool (Spacelift, Atlantis with a policy server) would fit better than a workflow file.
- If more than about five people apply regularly from more than one repository, one shared `production` environment will become a queue, and stacks should be split.
