variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "europe-west2" # London
}

variable "github_repository_id" {
  description = "numeric ID of the only repository allowed to use the pool (gh api repos/OWNER/NAME --jq .id)"
  type        = string
}

variable "github_owner_id" {
  description = "numeric ID of the repository owner"
  type        = string
}

variable "apply_roles" {
  description = "Roles the apply identity needs for the estate. Keep this list short."
  type        = list(string)
  default = [
    "roles/run.admin",
    "roles/artifactregistry.admin",
    "roles/pubsub.admin",
    "roles/secretmanager.admin",
    "roles/storage.admin",
    "roles/iam.serviceAccountAdmin",
    "roles/iam.serviceAccountUser",
    "roles/resourcemanager.projectIamAdmin",
  ]
}
