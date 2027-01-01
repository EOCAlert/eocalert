# The two secrets, kept in Secrets Manager. Terraform makes the values but never
# saves them in its state: "ephemeral" values and the _wo (write-only) settings
# are used once, then forgotten. A new value is made on every run, but only sent
# when its _wo_version changes.

resource "aws_secretsmanager_secret" "secrets" {
  for_each = toset(["secret-key", "database-password"])

  name = "eocalert/${each.value}"

  # Deleted with the install, not 30 days later: until then, AWS would keep the
  # name, and a new install couldn't use it.
  recovery_window_in_days = 0
}

# Django's signing key.
ephemeral "random_password" "secret_key" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret_version" "secret_key" {
  secret_id                = aws_secretsmanager_secret.secrets["secret-key"].id
  secret_string_wo         = ephemeral.random_password.secret_key.result
  secret_string_wo_version = var.secret_key_version

  # Make the new one before deleting the old one.
  lifecycle {
    create_before_destroy = true
  }
}

# The database's password. To make a new one, raise database_password_version: the
# database and the secret both get it, then the app restarts with it. For those few
# minutes, the app can't open new connections. Raise it too if an apply stops after
# making the database but before storing the secret.
ephemeral "random_password" "database" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret_version" "database_password" {
  secret_id                = aws_secretsmanager_secret.secrets["database-password"].id
  secret_string_wo         = ephemeral.random_password.database.result
  secret_string_wo_version = var.database_password_version

  lifecycle {
    create_before_destroy = true
  }

  # Stored once the database has it.
  depends_on = [aws_db_instance.eocalert]
}
