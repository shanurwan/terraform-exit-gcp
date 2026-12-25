# Handover: Terraform for the estate

For the engineer who owns this after me.

## Where things are

| What | Where |
|---|---|
| Terraform code | `estate/` (the service), `bootstrap/` (the pipeline's own access) |
| State | `gs://<project>-tfstate/estate/prod/`, versioned |
| Apply records and state copies | `gs://<project>-tfrecords/applies/` and `/state-copies/` |
| Policy | `policy/plan.rego`, tests in `policy/plan_test.rego` |
| Pipeline | `.github/workflows/terraform.yml` (plan on PR, apply on merge), `drift.yml` (06:00 UTC weekdays) |
| Settings | repository variables: `PROJECT_ID`, `STATE_BUCKET`, `RECORDS_BUCKET`, `WIF_PROVIDER`, `PLAN_SA`, `APPLY_SA`. No repository secrets. |

## Day to day

- Open a PR. Read the plan comment. A reviewer approves, you merge, CI applies.
- If the plan deletes or replaces anything, policy fails it. If that is intended, a reviewer adds the `allow-destroy` label, which starts a fresh plan with the label. Don't use "re-run": it reuses the old event and the old labels.
- A drift issue means someone changed the estate by hand. Either put the change in code, or let the next apply put it back. Say which in the issue before closing it.

## Things that will surprise you

- PR plans run with `-lock=false`, because the plan identity cannot write state. A PR plan during an apply can be stale. Apply always re-plans with the lock.
- Labels added by hand never show as drift (`drills/README.md`, drill F).
- After any `import`, the first plan shows `terraform_labels` and `deletion_protection` as changed. That is state only. Anything else changing on an import means the code and the resource differ.
- The apply identity cannot delete apply records or the state bucket. If a future change needs that, it is a change to `bootstrap/`, made by a person and reviewed.

## When things break

| Problem | First step |
|---|---|
| GitHub Actions down, change cannot wait | `docs/runbook-break-glass.md` |
| State looks wrong (missing resources, plan wants to create things that exist) | Stop applying. List object generations in the state bucket and restore the last good one (drill D, about 2 s). |
| State is gone entirely | `scripts/gen-imports.sh > estate/imports.tf`, plan until no changes, read every line (drill B). |
| CI apply fails with `getAccessToken` denied | The job is not in the `production` environment, or it is not on `main`. That is the design working. |

## Open items

- `bootstrap/` changes are applied by hand. Its state is local to whoever applied it; copy it to the records bucket after every change until it gets its own backend.
- Apply roles are still broad admin roles per service. Narrow them once the estate stops changing shape.
