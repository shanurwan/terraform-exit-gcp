package main

import rego.v1

rc(type, actions, after) := {"address": sprintf("%s.x", [type]), "mode": "managed", "type": type, "change": {"actions": actions, "after": after}}

test_replace_denied_without_label if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_storage_bucket", ["delete", "create"], {"public_access_prevention": "enforced"})]}
}

test_replace_allowed_with_label if {
  count(deny) == 0 with input as {"resource_changes": [rc("google_storage_bucket", ["delete", "create"], {"public_access_prevention": "enforced"})]}
    with data.run.allow_destroy as true
}

test_plain_update_allowed if {
  count(deny) == 0 with input as {"resource_changes": [rc("google_pubsub_topic", ["update"], {"name": "events"})]}
}

test_public_member_denied if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_cloud_run_v2_service_iam_member", ["create"], {"member": "allUsers"})]}
}

test_public_members_list_denied if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_project_iam_binding", ["create"], {"members": ["user:a@example.com", "allAuthenticatedUsers"]})]}
}

test_sa_key_denied if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_service_account_key", ["create"], {})]}
}

test_secret_version_denied if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_secret_manager_secret_version", ["create"], {})]}
}

test_bucket_without_pap_denied if {
  count(deny) == 1 with input as {"resource_changes": [rc("google_storage_bucket", ["create"], {"public_access_prevention": "inherited"})]}
}

test_clean_import_no_warning if {
  count(warn) == 0 with input as {"resource_changes": [object.union(rc("google_pubsub_topic", ["no-op"], {}), {"change": {"actions": ["no-op"], "after": {}, "importing": {"id": "projects/p/topics/events"}}})]}
}

test_import_with_update_warns if {
  count(warn) == 1 with input as {"resource_changes": [imported_update({"name": "a"}, {"name": "b"})]}
}

test_import_with_state_only_update_is_quiet if {
  count(warn) == 0 with input as {"resource_changes": [imported_update(
    {"name": "a", "terraform_labels": {}, "deletion_protection": true},
    {"name": "a", "terraform_labels": {"stack": "estate"}, "deletion_protection": false},
  )]}
}

imported_update(before, after) := {"address": "google_pubsub_topic.x", "mode": "managed", "type": "google_pubsub_topic", "change": {"actions": ["update"], "before": before, "after": after, "importing": {"id": "projects/p/topics/x"}}}
