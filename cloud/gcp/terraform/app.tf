# The app on Cloud Run, and the job that runs its migrations and manage.sh's
# commands. Terraform makes both, with their settings. deploy.sh changes only the
# image: the version of EOCAlert they run.

# The project's number, which is part of the app's own run.app address.
data "google_project" "eocalert" {
  project_id = var.project_id

  depends_on = [google_project_service.services]
}

locals {
  # With neon, the app waits until its password is stored: see outputs.tf.
  app = local.cloud_sql || var.database_password_version != null ? 1 : 0

  run_host = "eocalert-${data.google_project.eocalert.number}.${var.region}.run.app"
  hosts    = compact([local.run_host, var.host])

  # The image until the first deploy: Google's own "it's running" page.
  first_image = "us-docker.pkg.dev/cloudrun/container/hello"

  # With cloud_sql, the app reaches the database through a socket in this folder.
  sql_folder = "/cloudsql"

  # The app's settings, the same for the app and the job.
  settings = {
    APP_ENV              = var.mode
    ALLOWED_HOSTS        = join(",", local.hosts)
    CSRF_TRUSTED_ORIGINS = join(",", [for host in local.hosts : "https://${host}"])
    TRUSTED_PROXY_COUNT  = local.load_balancer == 1 ? "2" : "1" # Cloud Run itself, and the load balancer
    DATABASE_NAME        = "eocalert"
    DATABASE_USER        = local.cloud_sql ? "eocalert" : var.database_user
    DATABASE_HOST        = local.cloud_sql ? "${local.sql_folder}/${one(google_sql_database_instance.eocalert[*].connection_name)}" : var.database_host
  }

  # The two secrets: Cloud Run reads them from Secret Manager when a copy starts.
  # Each has an exact version, so every copy uses the same one.
  secrets = {
    SECRET_KEY = {
      secret  = "secret-key"
      version = google_secret_manager_secret_version.secret_key.version
    }
    DATABASE_PASSWORD = {
      secret  = "database-password"
      version = local.cloud_sql ? one(google_secret_manager_secret_version.database_password[*].version) : var.database_password_version
    }
  }
}

resource "google_cloud_run_v2_service" "eocalert" {
  count = local.app

  project  = var.project_id
  location = var.region
  name     = "eocalert"

  invoker_iam_disabled = true  # public, since EOCAlert does its own sign-in
  deletion_protection  = false # nothing is lost with it: the data is in the database

  # Who can reach it: with a load balancer, only that, so its own run.app address is closed.
  ingress = local.load_balancer == 1 ? "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" : "INGRESS_TRAFFIC_ALL"

  # How many copies run, for the whole app.
  scaling {
    min_instance_count = var.running ? var.min_instances : 0
    max_instance_count = var.max_instances
  }

  template {
    service_account = google_service_account.run.email

    containers {
      image = local.first_image

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle          = true # pay the full rate for the processor only during requests
        startup_cpu_boost = true # more processor while starting, so it starts faster
      }

      dynamic "env" {
        for_each = local.settings
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.secrets
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value.secret
              version = env.value.version
            }
          }
        }
      }

      dynamic "volume_mounts" {
        for_each = google_sql_database_instance.eocalert
        content {
          name       = "cloudsql"
          mount_path = local.sql_folder
        }
      }
    }

    dynamic "volumes" {
      for_each = google_sql_database_instance.eocalert
      content {
        name = "cloudsql"
        cloud_sql_instance {
          instances = [volumes.value.connection_name]
        }
      }
    }
  }

  # What deploy.sh changes: the image, the version visitors get (so an apply doesn't
  # undo a rollback), and the marks gcloud leaves.
  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      traffic,
      template[0].labels,
      client,
      client_version,
    ]
  }

  # It can't start before it may read the secrets and connect to the database.
  depends_on = [
    google_secret_manager_secret_iam_member.run,
    google_project_iam_member.run_cloud_sql,
  ]
}

resource "google_cloud_run_v2_job" "manage" {
  count = local.app

  project  = var.project_id
  location = var.region
  name     = "eocalert-manage"

  deletion_protection = false # nothing is lost with it

  template {
    template {
      service_account = google_service_account.run.email
      max_retries     = 0      # a failed migration needs a person
      timeout         = "600s" # stop it after 10 minutes

      containers {
        image = local.first_image

        # The migrations, unless manage.sh gives another command.
        command = ["python"]
        args    = ["manage.py", "migrate", "--noinput"]

        resources {
          limits = {
            cpu    = "1"
            memory = "512Mi"
          }
        }

        dynamic "env" {
          for_each = local.settings
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = local.secrets
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value.secret
                version = env.value.version
              }
            }
          }
        }

        dynamic "volume_mounts" {
          for_each = google_sql_database_instance.eocalert
          content {
            name       = "cloudsql"
            mount_path = local.sql_folder
          }
        }
      }

      dynamic "volumes" {
        for_each = google_sql_database_instance.eocalert
        content {
          name = "cloudsql"
          cloud_sql_instance {
            instances = [volumes.value.connection_name]
          }
        }
      }
    }
  }

  # What deploy.sh changes, as above.
  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      template[0].labels,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.run,
    google_project_iam_member.run_cloud_sql,
  ]
}
