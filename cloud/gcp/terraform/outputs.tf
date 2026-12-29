# What the module gives back. An install's main.tf passes both on.

output "settings" {
  description = "What the scripts need, one NAME=value per line. Empty until the app is made."
  value       = local.app == 0 ? null : <<-EOT
    PROJECT_ID=${var.project_id}
    REGION=${var.region}
    MODE=${var.mode}
    ADDRESS=https://${local.domain_mapping == 1 || local.run_app_closed ? var.host : local.run_host}
    DATABASE=${local.cloud_sql ? "Cloud SQL, ${one(google_sql_database_instance.eocalert[*].name)}" : "Neon, ${var.database_host}"}
    IMAGES=${google_artifact_registry_repository.images.registry_uri}/eocalert
    BUILDS=${google_storage_bucket.builds.name}
    BUILDER=${google_service_account.build.name}
    RUNNER=${google_service_account.run.email}
  EOT
}

output "reminders" {
  description = "What is left to do by hand, if anything."
  value       = one(compact(values(local.reminders)))
}

# At most one applies, and the others are null.
locals {
  reminders = {
    neon_password = local.app == 1 ? null : <<-EOT
      The app isn't made yet: it needs Neon's password. In Neon: Connect, your branch,
      Show password. Then run these two lines, one at a time. After the first, paste the
      password (it won't show) and press Return.
        read -rs password
        printf %s "$password" | gcloud secrets versions add database-password --data-file=- --project=${var.project_id}; unset password
      The second prints the version's number, such as 1. Set database_password_version to
      it in main.tf, then apply again.
    EOT

    domain_mapping = local.domain_mapping == 0 ? null : <<-EOT
      Add this at your DNS provider, if it isn't there yet (with Cloudflare: DNS only):
        ${join("\n  ", [for record in google_cloud_run_domain_mapping.eocalert[0].status[0].resource_records : "${record.type}   ${var.host}   ${record.rrdata}"])}
      https://${var.host} works once Google has made its certificate, usually within an hour.
    EOT

    load_balancer = local.load_balancer == 0 || local.run_app_closed ? null : <<-EOT
      1. Add these two at your DNS provider, if they aren't there yet (with Cloudflare: DNS only):
        A       ${var.host}   ${google_compute_address.eocalert[0].address}
        CNAME   ${google_certificate_manager_dns_authorization.eocalert[0].dns_resource_record[0].name}   ${google_certificate_manager_dns_authorization.eocalert[0].dns_resource_record[0].data}
         Keep both: Google also needs the CNAME each time it renews the certificate.
      2. Wait until https://${var.host} works, usually within an hour. Until then, it shows
         a certificate error.
      3. Close https://${local.run_host}, so everything goes through the load
         balancer: set run_app_open = false in main.tf, then apply.
    EOT
  }
}
