# The estate: a small service of the kind a UK team kept in an HCP Terraform
# workspace. An API on Cloud Run, its image registry, a queue with a
# dead-letter topic, an uploads bucket and one secret. Nothing here is special:
# the point is that every resource type has its own import ID format.

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }

  # Before the move this block was:
  #   cloud { organization = "..." workspaces { name = "estate-prod" } }
  backend "gcs" {
    prefix = "estate/prod"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  default_labels = {
    managed-by = "terraform"
    stack      = "estate"
  }
}

resource "google_artifact_registry_repository" "app" {
  repository_id = "app"
  format        = "DOCKER"
  description   = "API images"

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 20
    }
  }
}

resource "google_service_account" "api" {
  account_id   = "api-runtime"
  display_name = "API runtime"
}

resource "google_service_account" "frontend" {
  account_id   = "frontend"
  display_name = "Frontend, the only caller of the API"
}

# Logging from the runtime identity. Project-level IAM members have the least
# predictable import ID in this estate: "project role member".
resource "google_project_iam_member" "api_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.api.email}"
}

# The secret is declared here; its value is not. Values are added outside
# Terraform, so they never sit in state or in the pipeline.
resource "google_secret_manager_secret" "db_url" {
  secret_id = "db-url"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_iam_member" "api_db_url" {
  secret_id = google_secret_manager_secret.db_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.api.email}"
}

resource "google_pubsub_topic" "events" {
  name = "events"
}

resource "google_pubsub_topic" "events_dlq" {
  name = "events-dlq"
}

resource "google_pubsub_subscription" "events_worker" {
  name                 = "events-worker"
  topic                = google_pubsub_topic.events.id
  ack_deadline_seconds = 60

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.events_dlq.id
    max_delivery_attempts = 10
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }
}

resource "google_storage_bucket" "uploads" {
  name                        = "${var.project_id}-uploads"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true
  }
}

resource "google_cloud_run_v2_service" "api" {
  name                = "api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = google_service_account.api.email
    scaling {
      max_instance_count = 3
    }
    containers {
      image = var.api_image
      env {
        name  = "EVENTS_TOPIC"
        value = google_pubsub_topic.events.id
      }
    }
  }
}

resource "google_cloud_run_v2_service_iam_member" "frontend_invoker" {
  name     = google_cloud_run_v2_service.api.name
  location = google_cloud_run_v2_service.api.location
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.frontend.email}"
}

# Scratch topic for the allow-destroy drill; removed again by the next PR.
resource "google_pubsub_topic" "scratch" {
  name = "scratch"
}
