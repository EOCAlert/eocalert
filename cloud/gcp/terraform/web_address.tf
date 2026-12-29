# How host, the address people use, reaches the app: Google's regional load balancer
# (standard), or Cloud Run's domain mapping (low cost). Either way, the DNS records
# are added by hand: see reminders in outputs.tf.

locals {
  # Each waits until the app is made.
  load_balancer  = local.app == 1 && var.domain_routing == "load_balancer" ? 1 : 0
  domain_mapping = local.app == 1 && var.domain_routing == "domain_mapping" && var.host != "" ? 1 : 0

  # Whether the app's own run.app address is closed, so that everything goes through
  # the load balancer.
  run_app_closed = local.load_balancer == 1 && !var.run_app_open
}

# --- Domain mapping ---

resource "google_cloud_run_domain_mapping" "eocalert" {
  count = local.domain_mapping

  project  = var.project_id
  location = var.region
  name     = var.host

  metadata {
    namespace = var.project_id
  }

  spec {
    route_name = google_cloud_run_v2_service.eocalert[0].name
  }

  # One made by hand doesn't show this setting: without this line, Terraform would
  # replace it, and host would be offline until Google makes a new certificate.
  lifecycle {
    ignore_changes = [spec[0].certificate_mode]
  }
}

# --- Load balancer: where it runs ---

resource "google_compute_network" "eocalert" {
  count = local.load_balancer

  project                 = var.project_id
  name                    = "eocalert"
  auto_create_subnetworks = false # only the one below

  depends_on = [google_project_service.services]
}

# Where Google runs the load balancer's proxies, in the region.
resource "google_compute_subnetwork" "proxy" {
  count = local.load_balancer

  project       = var.project_id
  region        = var.region
  name          = "eocalert-proxy"
  network       = google_compute_network.eocalert[0].id
  purpose       = "REGIONAL_MANAGED_PROXY" # for regional load balancers only
  role          = "ACTIVE"
  ip_cidr_range = "10.129.0.0/23" # its private addresses, used by nothing else
}

# The public IP address, for the A record.
resource "google_compute_address" "eocalert" {
  count = local.load_balancer

  project = var.project_id
  region  = var.region
  name    = "eocalert"

  depends_on = [google_project_service.services]
}

# --- Load balancer: the certificate ---

# The CNAME record that proves to Google that this project may have a certificate
# for host.
resource "google_certificate_manager_dns_authorization" "eocalert" {
  count = local.load_balancer

  project  = var.project_id
  location = var.region
  name     = "eocalert"
  domain   = var.host
  type     = "PER_PROJECT_RECORD" # regional certificates need this type

  depends_on = [google_project_service.services]
}

# Google issues it once it finds the CNAME record, and renews it by itself.
resource "google_certificate_manager_certificate" "eocalert" {
  count = local.load_balancer

  project  = var.project_id
  location = var.region
  name     = "eocalert"

  managed {
    domains            = [var.host]
    dns_authorizations = [google_certificate_manager_dns_authorization.eocalert[0].id]
  }
}

# --- Load balancer: https, sent to the app ---
# A request goes through these from the last to the first: the forwarding rule (the IP
# address and port), the proxy (the certificate), the URL map, the backend, the app.

# Points at the Cloud Run service.
resource "google_compute_region_network_endpoint_group" "eocalert" {
  count = local.load_balancer

  project               = var.project_id
  region                = var.region
  name                  = "eocalert"
  network_endpoint_type = "SERVERLESS"

  cloud_run {
    service = google_cloud_run_v2_service.eocalert[0].name
  }

  depends_on = [google_project_service.services]
}

resource "google_compute_region_backend_service" "eocalert" {
  count = local.load_balancer

  project               = var.project_id
  region                = var.region
  name                  = "eocalert"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  protocol              = "HTTP" # not used to reach Cloud Run, but the default, TCP, is refused

  backend {
    group           = google_compute_region_network_endpoint_group.eocalert[0].id
    balancing_mode  = "UTILIZATION"
    capacity_scaler = 1 # all of its capacity
  }
}

resource "google_compute_region_url_map" "eocalert" {
  count = local.load_balancer

  project         = var.project_id
  region          = var.region
  name            = "eocalert"
  default_service = google_compute_region_backend_service.eocalert[0].id
}

resource "google_compute_region_target_https_proxy" "eocalert" {
  count = local.load_balancer

  project                          = var.project_id
  region                           = var.region
  name                             = "eocalert-https"
  url_map                          = google_compute_region_url_map.eocalert[0].id
  certificate_manager_certificates = [google_certificate_manager_certificate.eocalert[0].id]
}

# Billed by the hour, with the http one, so neither exists while paused.
resource "google_compute_forwarding_rule" "https" {
  count = var.running ? local.load_balancer : 0

  project               = var.project_id
  region                = var.region
  name                  = "eocalert-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  network               = google_compute_network.eocalert[0].id
  ip_address            = google_compute_address.eocalert[0].id
  port_range            = "443"
  target                = google_compute_region_target_https_proxy.eocalert[0].id

  # The proxies need their subnet first.
  depends_on = [google_compute_subnetwork.proxy]
}

# --- Load balancer: http, sent to https ---

resource "google_compute_region_url_map" "http" {
  count = local.load_balancer

  project = var.project_id
  region  = var.region
  name    = "eocalert-http"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false # keep what follows ? in the address
  }

  depends_on = [google_project_service.services]
}

resource "google_compute_region_target_http_proxy" "http" {
  count = local.load_balancer

  project = var.project_id
  region  = var.region
  name    = "eocalert-http"
  url_map = google_compute_region_url_map.http[0].id
}

resource "google_compute_forwarding_rule" "http" {
  count = var.running ? local.load_balancer : 0

  project               = var.project_id
  region                = var.region
  name                  = "eocalert-http"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  network               = google_compute_network.eocalert[0].id
  ip_address            = google_compute_address.eocalert[0].id
  port_range            = "80"
  target                = google_compute_region_target_http_proxy.http[0].id

  depends_on = [google_compute_subnetwork.proxy]
}
