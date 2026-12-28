# Where the images go, and the code and logs of each build.

resource "google_artifact_registry_repository" "images" {
  project       = var.project_id
  location      = var.region
  repository_id = "eocalert"
  format        = "DOCKER"

  # Only the 10 newest images stay, so going back still works.
  cleanup_policies {
    id     = "keep-10-newest"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }
  cleanup_policies {
    id     = "delete-older"
    action = "DELETE"
    condition {
      tag_state = "ANY"
    }
  }

  depends_on = [google_project_service.services]
}

# deploy.sh uploads the code here, and Cloud Build writes its logs here.
resource "google_storage_bucket" "builds" {
  project  = var.project_id
  name     = "${var.project_id}-builds"
  location = var.region

  uniform_bucket_level_access = true       # permissions for the whole bucket, not per file
  public_access_prevention    = "enforced" # never readable by the public

  # Files go after 30 days, so one uploaded by mistake doesn't stay.
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      age = 30
    }
  }
}
