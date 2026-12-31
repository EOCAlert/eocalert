# The settings an install's main.tf can give. One with a default can be left out.
# The choices are explained in local-terraform.example/aws-fargate-stg/main.tf.

variable "database_tier" {
  description = "The database size."
  type        = string
  default     = "db.t4g.micro"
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
