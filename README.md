# terraform-exit-gcp

Moving a Terraform estate off HCP Terraform to GitHub Actions in your own GCP project, and the drills that show it holds.

HCP Terraform was suspended on 9 December 2026 after unauthorised access and came back on 15 December with auto-apply off. This repository is one way out: plans on pull requests, applies on merge, no stored cloud credential, a policy check before every change, and a laptop path for when CI is down. Every claim below was tested against a real GCP project. The numbers are in [`drills/README.md`](drills/README.md).

## How it works

```
pull request ──► plan (tf-plan, read-only) ──► OPA policy ──► plan summary on the PR
merge to main ──► plan again, locked (tf-apply, production env only) ──► policy ──► apply ──► record + state copy
laptop, CI down ──► same scripts/tf.sh, one-hour grant, BREAK_GLASS_REASON required ──► record + state copy
06:00 UTC ──► read-only plan ──► issue if the estate drifted
```

- **No keys.** GitHub proves who it is with OIDC and gets a token for 15 or 30 minutes. The pool accepts this repository's numeric ID only. Project-wide user-managed service account keys: 0.
- **Two identities.** `tf-plan` reads the project and state and nothing else. `tf-apply` is trusted only for jobs in the `production` environment, which only `main` can use.
- **Policy on the plan**, in CI and on a laptop: nothing deleted or replaced without the `allow-destroy` label, no public IAM members, no service account keys, no secret values in state, no public buckets. 11 policy tests.
- **State you control.** Versioned GCS bucket, plus a copy after every apply in a records bucket the apply identity can write to but not delete from.
- **One script.** CI only installs tools and runs `scripts/tf.sh`, so the same steps run from a laptop.

## Layout

| Path | What |
|---|---|
| `bootstrap/` | State and records buckets, Workload Identity pool, plan and apply identities. Applied once, by a person. |
| `estate/` | The service: Cloud Run API, Artifact Registry, Pub/Sub with dead-letter topic, uploads bucket, one secret, IAM. |
| `scripts/tf.sh` | Plan or apply, with policy, records and state copy. |
| `scripts/gen-imports.sh` | Rebuild lost state: import blocks with every ID checked against the live project. |
| `policy/` | OPA rules and their tests. |
| `drills/` | What was tested and what it changed. |
| `docs/` | [ADR-0001](docs/adr-0001-where-terraform-runs.md), [break-glass runbook](docs/runbook-break-glass.md), [handover](docs/handover.md), [answers for leadership](docs/leadership-answers.md). |

## Using it

1. Apply `bootstrap/` from a laptop with your own short-lived credentials (`GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token)`), passing the project ID and the repository and owner IDs (`gh api repos/OWNER/NAME --jq '.id, .owner.id'`).
2. Create a `production` environment in the repository that allows `main` only, and set the six repository variables from the bootstrap outputs (listed in [the handover](docs/handover.md)).
3. Move existing state in: `terraform init -migrate-state` for a state export, or `scripts/gen-imports.sh` when there is none. Plan until it shows no changes, and read every line.
