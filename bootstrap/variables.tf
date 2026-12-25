variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "europe-west2" # London
}

variable "github_repository" {
  description = "owner/name of the only repository allowed to use the pool"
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
