# Rules every plan must pass before anything changes, in CI and on a laptop.
# Input: `terraform show -json tfplan`. Data: data.run.allow_destroy.
package main

import rego.v1

changes := [rc | some rc in input.resource_changes; rc.mode == "managed"]

allow_destroy if data.run.allow_destroy == true

# 1. Nothing is deleted or replaced unless a reviewer opted in with the
#    allow-destroy label. During an import rebuild this is the rule that
#    catches a wrong ID: Terraform plans to replace the real resource.
deny contains msg if {
  some rc in changes
  "delete" in rc.change.actions
  not allow_destroy
  verb := action_word(rc.change.actions)
  msg := sprintf("%s would be %s. Add the allow-destroy label if that is intended.", [rc.address, verb])
}

action_word(actions) := "replaced" if {
  "create" in actions
} else := "deleted"

# 2. No public access through IAM.
public_members := {"allUsers", "allAuthenticatedUsers"}

deny contains msg if {
  some rc in changes
  some m in iam_members(rc)
  m in public_members
  msg := sprintf("%s grants access to %s.", [rc.address, m])
}

iam_members(rc) := {rc.change.after.member} if {
  is_string(rc.change.after.member)
} else := {m | some m in rc.change.after.members}

# 3. No long-lived service account keys. Access is short-lived OIDC only.
deny contains msg if {
  some rc in changes
  rc.type == "google_service_account_key"
  "create" in rc.change.actions
  msg := sprintf("%s creates a service account key. Use Workload Identity Federation.", [rc.address])
}

# 4. Secret values never go through Terraform, so they never sit in state.
deny contains msg if {
  some rc in changes
  rc.type == "google_secret_manager_secret_version"
  msg := sprintf("%s puts a secret value in state. Add the value outside Terraform.", [rc.address])
}

# 5. Buckets are never public.
deny contains msg if {
  some rc in changes
  rc.type == "google_storage_bucket"
  rc.change.after != null
  rc.change.after.public_access_prevention != "enforced"
  msg := sprintf("%s must set public_access_prevention = \"enforced\".", [rc.address])
}

# During an import rebuild the goal is a plan with no changes. After an
# import the Google provider always shows two fields as changed that exist
# only in Terraform state: terraform_labels (not filled in on import) and
# deletion_protection (defaults to true on import). Applying those touches
# state, not the resource. Any other changed field means the code and the
# real resource differ: warn, so the reviewer reads that diff before merging.
state_only_fields := {"terraform_labels", "deletion_protection"}

changed_fields(rc) := {k |
  some k, v in rc.change.after
  v != object.get(rc.change.before, k, null)
}

warn contains msg if {
  some rc in changes
  rc.change.importing
  "update" in rc.change.actions
  real := changed_fields(rc) - state_only_fields
  count(real) > 0
  msg := sprintf("%s is imported AND changed in %v. Make the code match the resource first.", [rc.address, sort(real)])
}

warn contains msg if {
  some rc in changes
  rc.change.importing
  some a in rc.change.actions
  a in {"delete", "create"}
  msg := sprintf("%s is imported AND %v. The import ID is probably wrong.", [rc.address, rc.change.actions])
}
