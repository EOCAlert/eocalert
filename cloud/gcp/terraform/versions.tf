# The shared module: what one EOCAlert install is made of on Google Cloud.
# Each install's main.tf calls it with that install's settings. Never run
# Terraform in this folder: run cloud/terraform.sh <install>.

terraform {
  # 1.11 or newer: secrets can then be set without being saved in the state.
  required_version = ">= 1.11"

  required_providers {
    # ~> 8.12: 8.12 or newer, but not 9. Each install's .terraform.lock.hcl
    # records the exact version it uses.
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
    # Makes the passwords and the ending of the database's name.
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
