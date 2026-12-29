# One EOCAlert install on Google Cloud: its settings, and where its state is kept.
# (No passwords or keys here: they go in Secret Manager.)
#
# To start (use your own names in place of gcp-stg and laval-eocalert-gcp-stg):
#   1. Copy the local-terraform.example folder, and name the copy local-terraform.
#   2. Name this folder for your install, ending in -stg (staging) or -prd
#      (production), and fill in the settings below. For more installs, copy it.
#      Each install needs its own project and its own bucket for the state: with
#      another install's bucket, Terraform would change that install instead.
#   3. Create the Google Cloud project and link it to your billing account.
#   4. Create the bucket for the state, with the two commands below.
#   5. Sign in for Terraform: gcloud auth application-default login
#   6. cloud/terraform.sh gcp-stg init    # once: downloads what Terraform needs
#      cloud/terraform.sh gcp-stg plan    # shows what would change
#      cloud/terraform.sh gcp-stg apply   # makes it
#   7. cloud/gcp/new/deploy.sh gcp-stg    # puts EOCAlert on it, now and for each version
#   8. cloud/gcp/new/manage.sh gcp-stg createsuperuser    # the first admin
#   9. Add the DNS records that the last apply showed, under reminders, and follow
#      the steps there. To see them again, until run.app is closed:
#      cloud/terraform.sh gcp-stg output reminders
#
# To pause it between tests, so it isn't billed by the hour: cloud/gcp/new/stop.sh gcp-stg
# To start it again: cloud/gcp/new/start.sh gcp-stg
#
# To save your settings and share them with your team, make local-terraform its own
# private Git repo. EOCAlert's own repo ignores it, so pulling a new version leaves it alone.
#
# The bucket for the state, made once, before the first init:
#   gcloud storage buckets create gs://laval-eocalert-gcp-stg-terraform --project=laval-eocalert-gcp-stg --location=northamerica-northeast1 --uniform-bucket-level-access --public-access-prevention
#   gcloud storage buckets update gs://laval-eocalert-gcp-stg-terraform --versioning
# --uniform-bucket-level-access: permissions for the whole bucket, not per file.
# --public-access-prevention: never readable by the public.
# --versioning: keep older copies of the state, in case one is damaged.

terraform {
  # The state: Terraform's record of what it made. Use your bucket's name, the
  # project's ID then -terraform. (Terraform can't read project_id here.)
  backend "gcs" {
    bucket = "laval-eocalert-gcp-stg-terraform"
  }
}

locals {
  # The project's ID: your municipality's name, then -eocalert- and this folder's
  # name. At most 30 characters.
  project_id = "laval-eocalert-gcp-stg"

  # Region for the app, its images and its secrets, and with cloud_sql its database.
  #   "northamerica-northeast1"   # Montréal, keeps the data in Canada (standard)
  #   "northamerica-northeast2"   # Toronto, keeps the data in Canada (standard)
  #   "us-east4"                  # Northern Virginia, next to Neon's AWS us-east-1 (with Neon)
  region = "northamerica-northeast1"
}

provider "google" {
  project = local.project_id
  region  = local.region
}

# false while this install is paused. stop.sh and start.sh set it, in running.auto.tfvars.
variable "running" {
  type    = bool
  default = true
}

module "eocalert" {
  source = "../../cloud/gcp/terraform"

  project_id = local.project_id
  region     = local.region

  # The mode.
  #   "stg"   # staging, to try things
  #   "prd"   # production
  mode = "stg"

  # The database.
  #   "cloud_sql"   # Google's own Postgres (standard)
  #   "neon"        # In the US only (low cost)
  database_service = "cloud_sql"

  # The database size (for Cloud SQL only).
  #   "db-f1-micro"        # shared CPU, no SLA (standard)
  #   "db-custom-1-3840"   # 1 dedicated CPU, with an SLA (standard)
  database_tier = "db-f1-micro"

  # Before taking an install down for good, remove the # and apply: until then, the
  # database can't be deleted (for Cloud SQL only).
  # database_deletion_protection = false

  # The database's address and user (for Neon only).
  # The address must not contain -pooler.
  # database_host = "ep-example-87654321.us-east-1.aws.neon.tech"
  # database_user = "neondb_owner"

  # For a new Django signing key, remove the # and apply. It signs everyone out. For
  # another one later, raise the number by 1.
  # After a rollback, deploy again first: the older version still needs the old one.
  # secret_key_version = 2

  # Cloud SQL: for a new database password, remove the # and apply. For another one
  # later, raise the number by 1.
  # Neon: the version of the password you stored. The first apply says how.
  # After a rollback, deploy again first: the older version still needs the old one.
  # database_password_version = 2

  # The address people use. Required with load_balancer.
  host = "eocalert-stg.yourmunicipality.ca"

  # How host reaches the app.
  #   "load_balancer"    # Google Cloud's regional load balancer (standard)
  #   "domain_mapping"   # Cloud Run's domain mapping (low cost). Not in Montréal or
  #                      # Toronto, and Google advises against it for production.
  #                      # First verify your domain in Google Search Console, with
  #                      # the account that runs Terraform
  domain_routing = "load_balancer"

  # The app's own run.app address (for load_balancer only). Once https://host works, set
  # it to false and apply, so everything goes through the load balancer. Don't wait long:
  # until then, everyone at host counts as one visitor, and shares one sign-in limit.
  run_app_open = true

  # Set by stop.sh and start.sh, in running.auto.tfvars.
  running = var.running

  # How many copies of the app run.
  #   min_instances = 0   # scales to zero when unused; the first visit after 15 idle
  #                       # minutes waits about 4 seconds (low cost)
  #   min_instances = 1   # always on (standard)
  #   max_instances = 2   # the most copies, to cap the cost (low cost and standard)
  min_instances = 1
  max_instances = 2
}

# What the scripts in cloud/gcp/new/ read.
output "settings" {
  value = module.eocalert.settings
}

# What is left to do by hand, if anything.
output "reminders" {
  value = module.eocalert.reminders
}
