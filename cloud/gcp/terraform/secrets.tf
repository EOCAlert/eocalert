# The two secrets, kept in Secret Manager. Terraform makes the values but never
# saves them in its state: "ephemeral" values and the _wo (write-only) settings
# are used once, then forgotten. A new value is made on every run, but only sent
# when its _wo_version changes.

resource "google_secret_manager_secret" "secrets" {
  for_each = toset(["secret-key", "database-password"])

  project   = var.project_id
  secret_id = each.value

  # Kept only in this region.
  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }

  depends_on = [google_project_service.services]
}

# Django's signing key.
ephemeral "random_password" "secret_key" {
  length  = 64
  special = false
}

resource "google_secret_manager_secret_version" "secret_key" {
  secret                 = google_secret_manager_secret.secrets["secret-key"].id
  secret_data_wo         = ephemeral.random_password.secret_key.result
  secret_data_wo_version = "1"
}

# The database's password. Not for Neon, which makes its own: see outputs.tf.
ephemeral "random_password" "database" {
  count = local.cloud_sql ? 1 : 0

  length  = 64
  special = false
}

resource "google_secret_manager_secret_version" "database_password" {
  count = local.cloud_sql ? 1 : 0

  secret                 = google_secret_manager_secret.secrets["database-password"].id
  secret_data_wo         = ephemeral.random_password.database[0].result
  secret_data_wo_version = "1"

  # Stored once the database user has it. Both must get it in the same run.
  depends_on = [google_sql_user.eocalert]
}
