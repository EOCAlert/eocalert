# The two accounts EOCAlert uses, each with only the permissions it needs.
# (An _iam_member adds one permission, and leaves any others alone.)

# The account Cloud Run runs as.
resource "google_service_account" "run" {
  project    = var.project_id
  account_id = "eocalert-run"

  depends_on = [google_project_service.services]
}

# Read the two secrets, and no others.
resource "google_secret_manager_secret_iam_member" "run" {
  for_each = google_secret_manager_secret.secrets

  secret_id = each.value.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.run.member
}

# Connect to Cloud SQL.
resource "google_project_iam_member" "run_cloud_sql" {
  count = local.cloud_sql ? 1 : 0

  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = google_service_account.run.member
}

# The account Cloud Build builds as, rather than Google's default one, which
# would need Compute Engine.
resource "google_service_account" "build" {
  project    = var.project_id
  account_id = "eocalert-build"

  depends_on = [google_project_service.services]
}

# In the build storage: read and write files, and see the bucket's settings, which
# Cloud Build checks before it starts.
resource "google_storage_bucket_iam_member" "build" {
  for_each = toset(["roles/storage.objectUser", "roles/storage.bucketViewer"])

  bucket = google_storage_bucket.builds.name
  role   = each.value
  member = google_service_account.build.member
}

# Add images to the image storage, not delete them.
resource "google_artifact_registry_repository_iam_member" "build" {
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.build.member
}

# Write the build's lines to Cloud Logging.
resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = google_service_account.build.member
}
