# The database, on Amazon RDS.

# Where it may run: the private subnets.
resource "aws_db_subnet_group" "eocalert" {
  name       = "eocalert"
  subnet_ids = aws_subnet.private[*].id
}

# The last backup outlives the install, so each install gets its own ending, such as
# eocalert-last-4f2a.
resource "random_id" "last_backup" {
  byte_length = 2
}

# The Postgres server. Making it takes 5 to 10 minutes.
resource "aws_db_instance" "eocalert" {
  identifier     = "eocalert"
  engine         = "postgres"
  engine_version = "18" # AWS installs the small updates, such as 18.4, by itself
  instance_class = var.database_tier

  db_name             = "eocalert"
  username            = "eocalert" # the user EOCAlert signs in as
  password_wo         = ephemeral.random_password.database.result
  password_wo_version = var.database_password_version

  # Storage starts at 20 GB, the smallest, and grows by itself if needed.
  storage_type          = "gp3"
  allocated_storage     = 20
  max_allocated_storage = 100
  storage_encrypted     = true

  # Only the app can reach it. (RDS refuses unencrypted connections by itself.)
  db_subnet_group_name   = aws_db_subnet_group.eocalert.name
  vpc_security_group_ids = [aws_security_group.database.id]
  publicly_accessible    = false

  backup_window           = "07:00-08:00" # every night, in UTC (2 to 4 a.m. Eastern)
  backup_retention_period = 7             # days each backup is kept

  # When AWS may restart it for small updates, every few months.
  maintenance_window = var.database_maintenance_window

  # AWS refuses to delete it until this is false, and applied. Then it makes one
  # last backup, which stays (and is billed) until you delete it yourself. A database
  # restored from it needs a new password: the old one is deleted with the install.
  deletion_protection       = var.database_deletion_protection
  final_snapshot_identifier = "eocalert-last-${random_id.last_backup.hex}"

  # Make a change now, not at the weekly maintenance time. A new size restarts it.
  apply_immediately = true
}

# --- While paused ---

# stop.sh stops the database, but after 7 days AWS starts it by itself, for updates. So
# this stops it again every day, after the nightly backup. If it's already stopped, AWS
# refuses, and nothing changes.
resource "aws_scheduler_schedule" "stop_database" {
  count = var.running ? 0 : 1

  name                = "eocalert-stop-database"
  schedule_expression = "cron(0 9 * * ? *)" # every day at 09:00 UTC

  flexible_time_window {
    mode = "OFF" # at that time, not around it
  }

  target {
    arn      = "arn:aws:scheduler:::aws-sdk:rds:stopDBInstance" # what it does
    role_arn = aws_iam_role.pause.arn
    input    = jsonencode({ DbInstanceIdentifier = aws_db_instance.eocalert.identifier })

    retry_policy {
      maximum_retry_attempts = 0 # the next try is tomorrow's
    }
  }
}
