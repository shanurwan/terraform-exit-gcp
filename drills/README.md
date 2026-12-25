# Drills

Each drill ran against the real estate in a test GCP project on 25 December 2026. Plans and policy output are in `results/`.

| # | Drill | What happened |
|---|---|---|
| 0 | Move state off the old backend | Local state (standing in for the HCP workspace export) moved to GCS with `init -migrate-state` in 20 s. `tf.sh plan`: no changes, policy passed. |
| A | What a pull request can reach | Apply token from a PR job: refused by GCP (`iam.serviceAccounts.getAccessToken` denied). Job declaring `environment: production` from the PR: refused by GitHub, "Branch refs/pull/1/merge is not allowed to deploy to production". Plan identity overwriting state: HTTP 403. The normal plan job ran and posted its summary. |
| B | No state copy at all | `gen-imports.sh` read 12 IDs from the live project and checked each one in 11 s. First plan: 12 to import, 0 to add, **7 to change**, 0 to destroy. All 7 were fields that exist only in state (see below). After applying the imports the second plan showed no changes, and the Cloud Run service still had 1 revision, so nothing in GCP changed. |
| C | A wrong but real import ID | A plausible decoy bucket (`...-uploads-v1`) passed the ID check, because it exists. The plan showed **1 to destroy**: Terraform would delete the decoy and create the bucket the code names. Policy failed the plan (exit 1). Nothing was applied. |
| D | A bad write to state | `terraform state rm` on 3 resources in production state. The plan then wanted to create 3 resources that already exist. Restoring the previous object generation took 2.0 s. Plan: no changes. |
| E | Break-glass from a laptop | `tf.sh apply` without `BREAK_GLASS_REASON`: refused, exit 2. Impersonating the apply identity without a grant: `PERMISSION_DENIED`. With a one-hour conditional grant: apply ran, record and state copy written, grant removed afterwards (0 token-creator bindings left). |
| F | Drift | Ack deadline changed by hand from 60 to 30: the morning plan opened an issue with the diff. A label added by hand was **not** reported. |
| G | A real change end to end | PR raising Cloud Run max instances 3 to 4: plan comment "0 to add, 1 to change, 0 to destroy", merged, applied by CI with no stored credential. Live value: 4. |
| H | An intended delete | PR removing a topic: policy failed the plan. Adding `allow-destroy` started a fresh plan, which passed. After merge the apply job read the label from the merged PR itself, applied "1 destroyed", and wrote a record and a state copy. |

## What the drills changed in the design

- **Immutable OIDC subjects (drill 0, first CI run).** The first apply in CI was refused. GitHub now issues token subjects built from numeric IDs for new repositories (`repo:owner@<id>/name@<id>:environment:production`), so a binding written as `repo:owner/name:environment:production` never matched. The pool now trusts the repository ID and owner ID, and apply trusts `<repository id>:production`. That is also safer: a deleted repository's name can be registered again by someone else, its ID cannot.
- **The apply identity could delete its own records (drill E).** Project-wide `roles/storage.admin` reached the records bucket, and a delete returned HTTP 204. Object versioning kept the record, so it was restored. `storage.admin` now carries a condition that excludes the state and records buckets. After the change: delete record 403, create record 200, delete state bucket 403, estate bucket still managed.
- **State-only diffs after import (drill B).** After an import the Google provider always shows `terraform_labels` (not filled in on import) and `deletion_protection` (defaults to true) as changed. Applying them touches state only. The policy now stays quiet when those are the only changed fields, and warns on any other field.
- **Labels are invisible to drift detection (drill F).** Since Google provider v5, `labels` only manages the keys in code, so a label added by hand never appears in a plan. If labels matter (cost allocation, data classification), check `effective_labels` separately or enforce them with an organisation policy.
- **A failing policy showed a green check (drill H).** The plan step piped `tf.sh` through `tee`, and GitHub runs `run:` steps without `pipefail`, so the step took the exit code of `tee`. The PR comment said FAIL while the check passed. The step now sets `-o pipefail`, and the same PR then showed a failing check until the label was added.
