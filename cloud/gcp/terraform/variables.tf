# The settings an install's main.tf can give. One with a default can be left out.
# The choices are explained in local-terraform.example/gcp-stg/main.tf.

variable "project_id" {
  description = "The Google Cloud project's ID."
  type        = string
}

variable "mode" {
  description = "stg (staging) or prd (production)."
  type        = string

  validation {
    condition     = contains(["stg", "prd"], var.mode)
    error_message = "mode must be stg or prd."
  }
}

variable "region" {
  description = "Region for the app, its images and its secrets, and with cloud_sql its database."
  type        = string
}

variable "database_service" {
  description = "The database: cloud_sql or neon."
  type        = string

  validation {
    condition     = contains(["cloud_sql", "neon"], var.database_service)
    error_message = "database_service must be cloud_sql or neon."
  }
}

variable "database_tier" {
  description = "The database size (for Cloud SQL only)."
  type        = string
  default     = "db-f1-micro"
}

variable "database_deletion_protection" {
  description = "Refuse to delete the database (for Cloud SQL only)."
  type        = bool
  default     = true
}

variable "database_host" {
  description = "The database's address (for Neon only)."
  type        = string
  default     = ""

  validation {
    condition     = var.database_service != "neon" || var.database_host != ""
    error_message = "With neon, set database_host."
  }

  validation {
    condition     = !strcontains(var.database_host, "-pooler")
    error_message = "database_host must be Neon's direct address, without -pooler."
  }
}

variable "database_user" {
  description = "The database's user (for Neon only)."
  type        = string
  default     = ""

  validation {
    condition     = var.database_service != "neon" || var.database_user != ""
    error_message = "With neon, set database_user."
  }
}

variable "database_password_version" {
  description = "Cloud SQL: raise it by 1 for a new password. Neon: the stored password's version."
  type        = number
  default     = null
}

variable "secret_key_version" {
  description = "Raise it by 1 for a new Django signing key, which signs everyone out."
  type        = number
  default     = 1
}

variable "host" {
  description = "The address people use, without https://."
  type        = string
  default     = ""

  # A name only: a comma, * or leading dot would let other addresses through.
  validation {
    condition     = var.host == "" || can(regex("^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", var.host))
    error_message = "host must be a name only, such as eocalert.yourmunicipality.ca."
  }
}

variable "domain_routing" {
  description = "How host reaches the app: load_balancer or domain_mapping."
  type        = string

  validation {
    condition     = contains(["load_balancer", "domain_mapping"], var.domain_routing)
    error_message = "domain_routing must be load_balancer or domain_mapping."
  }

  validation {
    condition     = var.domain_routing != "load_balancer" || var.host != ""
    error_message = "With load_balancer, set host."
  }
}

variable "run_app_open" {
  description = "Keep the app's own run.app address open (for load_balancer only)."
  type        = bool
  default     = true
}

variable "running" {
  description = "false while paused. stop.sh and start.sh set it."
  type        = bool
  default     = true
}

variable "min_instances" {
  description = "The fewest copies of the app: 0 scales to zero when unused."
  type        = number
  default     = 0
}

variable "max_instances" {
  description = "The most copies of the app, to cap the cost."
  type        = number
  default     = 2
}
