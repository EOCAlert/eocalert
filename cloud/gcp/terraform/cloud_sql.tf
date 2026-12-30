# The database, with cloud_sql. (With neon, it's made in Neon.)

locals {
  # True when the database is on Cloud SQL, false when it's on Neon.
  cloud_sql = var.database_service == "cloud_sql"
}

# Google keeps a deleted instance's name for about a week, so each gets its own
# ending, such as eocalert-4f2a.
resource "random_id" "database" {
  count = local.cloud_sql ? 1 : 0

  byte_length = 2
}

# The Postgres server. Making it takes 5 to 10 minutes.
resource "google_sql_database_instance" "eocalert" {
  count = local.cloud_sql ? 1 : 0

  project          = var.project_id
  name             = "eocalert-${random_id.database[0].hex}"
  region           = var.region
  database_version = "POSTGRES_18"

  # Terraform refuses to delete it until this is false, and applied.
  deletion_protection = var.database_deletion_protection

  settings {
    tier    = var.database_tier
    edition = "ENTERPRISE" # the edition that offers the small tiers

    # While paused, it's stopped: only its storage, backups and public IP address
    # are billed. (The address is free while it runs.)
    activation_policy = var.running ? "ALWAYS" : "NEVER"

    # Google refuses to delete it too, such as from the console.
    deletion_protection_enabled = var.database_deletion_protection

    # Storage starts at 10 GB, the smallest, and grows by itself if needed.

    backup_configuration {
      enabled    = true
      start_time = "07:00"    # every night at 07:00 UTC (2 or 3 a.m. Eastern)
      location   = var.region # Google's default may be outside the country
    }

    # It has a public IP address, but refuses direct connections: only a Google account
    # allowed to use Cloud SQL gets through, such as the one Cloud Run runs as.
    ip_configuration {
      ssl_mode = "ENCRYPTED_ONLY" # refuse unencrypted connections
    }
  }

  depends_on = [google_project_service.services]
}

resource "google_sql_database" "eocalert" {
  count = local.cloud_sql ? 1 : 0

  project  = var.project_id
  instance = google_sql_database_instance.eocalert[0].name
  name     = "eocalert"
}

# The user EOCAlert signs in as.
resource "google_sql_user" "eocalert" {
  count = local.cloud_sql ? 1 : 0

  project             = var.project_id
  instance            = google_sql_database_instance.eocalert[0].name
  name                = "eocalert"
  password_wo         = ephemeral.random_password.database[0].result
  password_wo_version = local.database_password_version
}
