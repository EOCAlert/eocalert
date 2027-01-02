# What the module gives back. An install's main.tf passes both on.

output "settings" {
  description = "What the scripts need, one NAME=value per line. Empty until certificate_ready is true."
  value       = !var.certificate_ready ? null : <<-EOT
    PROFILE=${var.profile}
    REGION=${data.aws_region.current.region}
    MODE=${var.mode}
    ADDRESS=https://${var.host}
    RUNNING=${var.running}
    DESIRED_COUNT=${var.desired_count}
    BUILDS=${aws_s3_bucket.builds.bucket}
    SUBNETS=${join(",", aws_subnet.public[*].id)}
    SECURITY_GROUP=${aws_security_group.app.id}
  EOT
}

locals {
  # AWS gives a list of records, with one for each name in the certificate: only host.
  certificate_record = one(aws_acm_certificate.eocalert.domain_validation_options)
}

output "reminders" {
  description = "What is left to do by hand, if anything."
  value       = !var.running ? "Paused. After start.sh, one DNS record needs a change, which it shows." : <<-EOT
    Add these two at your DNS provider, if they aren't there yet (with Cloudflare: DNS only):
      CNAME   ${var.host}   ${aws_lb.eocalert[0].dns_name}
      CNAME   ${trimsuffix(local.certificate_record.resource_record_name, ".")}   ${trimsuffix(local.certificate_record.resource_record_value, ".")}
    Keep both: AWS also needs the second each time it renews the certificate.
    %{~if !var.certificate_ready}
    The app isn't made yet: it waits for the certificate, which AWS usually issues within
    an hour of finding the second record. To see if it's ready, run this until it says ISSUED:
      aws acm describe-certificate --certificate-arn ${aws_acm_certificate.eocalert.arn} --query Certificate.Status --region ${data.aws_region.current.region} --profile ${var.profile}
    Then set certificate_ready = true in main.tf, and apply again.
    %{~endif}
  EOT
}
