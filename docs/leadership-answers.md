# Four questions for leadership, answered for this estate

After the HCP Terraform suspension (9 to 15 December 2026), these are the questions a non-engineer should be able to get answered in a sentence each.

**1. Is auto-apply still off, and what is waiting on it?**
Nothing runs in HCP Terraform any more. Changes apply on merge to `main` in GitHub Actions, after a plan, a policy check and a review. There is no queue of waiting changes.

**2. Which credentials does the pipeline hold, and have they been reviewed?**
None that last. GitHub gets a token for 15 minutes (plan) or 30 minutes (apply) each run, and only from this repository's ID. There are no service account keys in the project and no secrets in the repository.

**3. Have we checked our own logs, and what did we find?**
Every apply writes a record (who, why, commit, plan hash) before it runs, to a bucket the pipeline cannot delete from. GCP's Admin Activity log shows every change and every break-glass grant.

**4. Who decides where the pipeline lives next, and by when?**
Decided: GitHub Actions in our own project, ADR-0001. That record lists what would make the decision wrong, so it can be revisited on evidence, not on the next outage.
