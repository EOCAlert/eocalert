# The Google Cloud services EOCAlert uses, turned on in the project.

locals {
  cloud_sql = var.database_service == "cloud_sql"

  services = concat(
    [
      "artifactregistry.googleapis.com",     # Artifact Registry, which stores the images
      "cloudbuild.googleapis.com",           # Cloud Build, which builds the images
      "cloudresourcemanager.googleapis.com", # the project's permissions, for Terraform
      "iam.googleapis.com",                  # IAM, the accounts and their permissions
      "run.googleapis.com",                  # Cloud Run, which runs EOCAlert
      "secretmanager.googleapis.com",        # Secret Manager, which keeps the secrets
    ],
    local.cloud_sql ? ["sqladmin.googleapis.com"] : [],
    var.domain_routing == "load_balancer" ? [
      "certificatemanager.googleapis.com", # Certificate Manager, for https
      "compute.googleapis.com",            # Compute Engine, which has the load balancer
    ] : [],
  )
}

resource "google_project_service" "services" {
  for_each = toset(local.services)

  project = var.project_id
  service = each.value

  # Taken off the list, it stays on: something else in the project may use it.
  disable_on_destroy = false
}
