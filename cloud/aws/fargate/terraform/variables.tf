# The settings an install's main.tf can give. One with a default can be left out.
# The choices are explained in local-terraform.example/aws-fargate-stg/main.tf.

variable "profile" {
  description = "The AWS profile you sign in with, for the scripts."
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

variable "host" {
  description = "The address people use, without https://."
  type        = string

  # A name only: a comma, * or leading dot would let other addresses through.
  validation {
    condition     = can(regex("^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", var.host))
    error_message = "host must be a name only, such as eocalert.yourmunicipality.ca."
  }
}

variable "certificate_ready" {
  description = "true once AWS has issued the certificate for host."
  type        = bool
  default     = false
}

variable "running" {
  description = "false while paused. stop.sh and start.sh set it."
  type        = bool
  default     = true
}

variable "desired_count" {
  description = "How many copies of the app run."
  type        = number
  default     = 1
}

variable "database_tier" {
  description = "The database size."
  type        = string
  default     = "db.t4g.micro"
}

variable "database_maintenance_window" {
  description = "The weekly hour when AWS may restart the database for updates, in UTC."
  type        = string
  default     = "tue:15:00-tue:16:00"
}

variable "database_deletion_protection" {
  description = "Refuse to delete the database."
  type        = bool
  default     = true
}

variable "database_password_version" {
  description = "Raise it by 1 for a new database password."
  type        = number
  default     = 1
}

variable "secret_key_version" {
  description = "Raise it by 1 for a new Django signing key, which signs everyone out."
  type        = number
  default     = 1
}
