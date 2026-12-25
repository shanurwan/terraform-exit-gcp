# Bootstrap: everything the pipeline needs before it can run itself.
# Applied once by a person, from a laptop, with their own short-lived
# credentials. After this, no long-lived key exists anywhere.

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

data "google_project" "this" {}

# --- State -----------------------------------------------------------------

# Object versioning keeps every previous state file. A bad apply or a deleted
# state is a restore of an older generation, not a rebuild.
resource "google_storage_bucket" "state" {
  name                        = "${var.project_id}-tfstate"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      num_newer_versions = 50
    }
    action {
      type = "Delete"
    }
  }
}

# A second bucket for the state copy and the break-glass log. The apply
# identity can write here but cannot delete, so a record cannot be removed
# by the same credential that made the change.
resource "google_storage_bucket" "records" {
  name                        = "${var.project_id}-tfrecords"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true
  }
}

# --- Identities --------------------------------------------------------------

# Plan runs on every pull request. It can read everything and change nothing.
resource "google_service_account" "plan" {
  account_id   = "tf-plan"
  display_name = "Terraform plan (pull requests, read-only)"
}

# Apply runs only after merge to main, from the protected environment.
resource "google_service_account" "apply" {
  account_id   = "tf-apply"
  display_name = "Terraform apply (main branch only)"
}

resource "google_project_iam_member" "plan_viewer" {
  for_each = toset([
    "roles/viewer",
    "roles/iam.securityReviewer", # read IAM policies in the plan
    "roles/secretmanager.viewer", # secret metadata, never secret values
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.plan.email}"
}

# Apply gets the roles the estate needs, not Owner or Editor.
resource "google_project_iam_member" "apply_roles" {
  for_each = toset(var.apply_roles)
  project  = var.project_id
  role     = each.value
  member   = "serviceAccount:${google_service_account.apply.email}"
}

# Storage admin for the estate's buckets, but never for the state or records
# buckets. Without this condition the apply identity could delete its own
# apply records (drill E found exactly that: HTTP 204 on the delete).
resource "google_project_iam_member" "apply_storage" {
  project = var.project_id
  role    = "roles/storage.admin"
  member  = "serviceAccount:${google_service_account.apply.email}"

  condition {
    title      = "not-state-or-records"
    expression = "!(resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.state.name}\") || resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.records.name}\"))"
  }
}

# State access: plan can only read, so a pull request can never write or
# delete state. PR plans run with -lock=false for that reason (ADR-0001).
# Apply reads, writes and takes the lock.
resource "google_storage_bucket_iam_member" "state_plan" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.plan.email}"
}

resource "google_storage_bucket_iam_member" "state_apply" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.apply.email}"
}

resource "google_storage_bucket_iam_member" "records_apply" {
  bucket = google_storage_bucket.records.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.apply.email}"
}

resource "google_storage_bucket_iam_member" "records_plan_read" {
  bucket = google_storage_bucket.records.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.plan.email}"
}

# --- GitHub OIDC (Workload Identity Federation) -----------------------------

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"
}

# Only tokens from this one repository are accepted at all. The check uses
# the numeric repository and owner IDs, not the name: a deleted repository's
# name can be registered again by someone else, its ID cannot.
resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-actions"
  display_name                       = "GitHub Actions OIDC"

  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository"    = "assertion.repository"
    "attribute.repository_id" = "assertion.repository_id"
    # "<repository id>:<environment>", or "<repository id>:none" for jobs
    # without an environment. Apply trusts only "<id>:production".
    "attribute.repo_env"     = "assertion.repository_id + ':' + (has(assertion.environment) ? assertion.environment : 'none')"
    "attribute.ref"          = "assertion.ref"
    "attribute.event_name"   = "assertion.event_name"
    "attribute.environment"  = "assertion.environment"
    "attribute.workflow_ref" = "assertion.job_workflow_ref"
  }

  attribute_condition = "assertion.repository_id == '${var.github_repository_id}' && assertion.repository_owner_id == '${var.github_owner_id}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

locals {
  pool = google_iam_workload_identity_pool.github.name
}

# Any workflow run in the repository may plan.
resource "google_service_account_iam_member" "plan_wif" {
  service_account_id = google_service_account.plan.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${local.pool}/attribute.repository_id/${var.github_repository_id}"
}

# Only a job running in the "production" environment may apply. GitHub sets
# the environment claim only for jobs that declare that environment, and the
# environment allows the main branch only. This binds on attributes, not on
# the token subject: GitHub now issues immutable subjects
# ("repo:owner@<id>/name@<id>:...") for new repositories, so a binding
# written against "repo:owner/name:environment:production" never matches.
resource "google_service_account_iam_member" "apply_wif" {
  service_account_id = google_service_account.apply.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${local.pool}/attribute.repo_env/${var.github_repository_id}:production"
}

# --- Break-glass -------------------------------------------------------------

# Nobody holds standing rights to impersonate the apply identity. The
# break-glass runbook grants roles/iam.serviceAccountTokenCreator to one
# person with an IAM condition that expires after one hour, and the grant
# itself lands in the Admin Activity audit log. See docs/runbook-break-glass.md.
