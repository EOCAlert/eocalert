# What the module gives back. An install's main.tf passes both on.

output "settings" {
  description = "What deploy.sh and manage.sh need, one NAME=value per line. Empty until the app is made."
  value       = local.app == 0 ? null : <<-EOT
    PROJECT_ID=${var.project_id}
    REGION=${var.region}
    MODE=${var.mode}
    ADDRESS=https://${var.domain_routing == "domain_mapping" && var.host != "" ? var.host : local.run_host}
    DATABASE=${local.cloud_sql ? "Cloud SQL, ${one(google_sql_database_instance.eocalert[*].name)}" : "Neon, ${var.database_host}"}
    IMAGES=${google_artifact_registry_repository.images.registry_uri}/eocalert
    BUILDS=${google_storage_bucket.builds.name}
    BUILDER=${google_service_account.build.name}
    RUNNER=${google_service_account.run.email}
  EOT
}

output "reminders" {
  description = "What is left to do by hand, if anything."
  value       = local.app == 1 ? null : <<-EOT
    The app isn't made yet: it needs Neon's password. In Neon: Connect, your branch,
    Show password. Then run these two lines, one at a time. After the first, paste the
    password (it won't show) and press Return.
      read -rs password
      printf %s "$password" | gcloud secrets versions add database-password --data-file=- --project=${var.project_id}; unset password
    The second prints the version's number, such as 1. Set database_password_version to
    it in main.tf, then apply again.
  EOT
}
