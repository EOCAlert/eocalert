# The shared module: what one EOCAlert install is made of on AWS, with Fargate.
# Each install's main.tf calls it with that install's settings. Never run
# Terraform in this folder: run cloud/terraform.sh <install>.

terraform {
  # 1.11 or newer: secrets can then be set without being saved in the state.
  required_version = ">= 1.11"

  required_providers {
    # ~> 6.75: 6.75 or newer, but not 7. Each install's .terraform.lock.hcl
    # records the exact version it uses.
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    # Makes the passwords and the ending of the last backup's name.
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
