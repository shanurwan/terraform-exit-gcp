# Runbook: apply from a laptop when CI is down

Use this only when a change cannot wait for GitHub Actions to come back. Everything here leaves a record.

## 1. Say what you are doing

Post in the team channel: what is broken, what you will change, and that you are starting break-glass. One other engineer must reply before you go on.

## 2. Grant yourself one hour

An owner of the project runs this. The grant expires on its own:

```sh
EXPIRES=$(date -u -d '+1 hour' +%FT%TZ)
gcloud iam service-accounts add-iam-policy-binding "tf-apply@$PROJECT_ID.iam.gserviceaccount.com" \
  --member="user:you@company.co.uk" \
  --role=roles/iam.serviceAccountTokenCreator \
  --condition="expression=request.time < timestamp('$EXPIRES'),title=break-glass,description=<ticket or incident id>"
```

The grant itself lands in the Admin Activity audit log.

## 3. Run the same script CI runs

```sh
export PROJECT_ID=... STATE_BUCKET=... RECORDS_BUCKET=...
export GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token \
  --impersonate-service-account="tf-apply@$PROJECT_ID.iam.gserviceaccount.com")
export BREAK_GLASS_REASON="INC-123: GitHub Actions outage, rotating leaked DB URL"
scripts/tf.sh plan estate     # read the plan
scripts/tf.sh apply estate    # locked plan, policy check, apply, state copy
```

`tf.sh` refuses a laptop apply without `BREAK_GLASS_REASON`. It writes a record (who, why, commit, plan hash) to `records/applies/` before it applies, and a state copy after.

## 4. Close it

- Remove the grant (or let it expire), and check it is gone:
  `gcloud iam service-accounts get-iam-policy tf-apply@$PROJECT_ID.iam.gserviceaccount.com`
- Push the change to a branch and open a PR the same day, so `main` matches what you applied. The next CI plan should show no changes.
- Link the record from `records/applies/` in the incident notes.
