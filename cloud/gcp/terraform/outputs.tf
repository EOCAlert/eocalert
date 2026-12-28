# What Terraform prints after an apply. An install's main.tf passes it on.

output "neon_password" {
  description = "With Neon, how to store its password. Nothing with Cloud SQL."
  value       = local.cloud_sql ? null : <<-EOT
    If you haven't yet, store Neon's password. In Neon: Connect, your branch, Show
    password. Then run these two lines, one at a time. After the first, paste the
    password (it won't show) and press Return.
      read -rs password
      printf %s "$password" | gcloud secrets versions add database-password --data-file=- --project=${var.project_id}; unset password
  EOT
}
