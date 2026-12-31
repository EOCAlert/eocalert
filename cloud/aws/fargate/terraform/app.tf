# The app on Fargate, which runs containers with no server to look after. AWS calls a
# running copy a "task", and a "task definition" says what a copy runs, with which
# settings. Terraform makes both. deploy.sh changes only the image: the version of
# EOCAlert they run.

data "aws_region" "current" {}

# The image storage's labels, to see if there has been a deploy.
data "aws_ecr_images" "images" {
  repository_name = aws_ecr_repository.images.name

  depends_on = [aws_ecr_repository.images]
}

locals {
  # Has there been a deploy? Until then, no copies run, since there's no image.
  # (coalesce: with no images at all, AWS's list is null, so use an empty one.)
  deployed = contains(coalesce(data.aws_ecr_images.images.image_ids, [])[*].image_tag, "live")

  # The app's settings, the same for the app and the migrations.
  settings = {
    APP_ENV              = var.mode
    ALLOWED_HOSTS        = var.host
    CSRF_TRUSTED_ORIGINS = "https://${var.host}"
    TRUSTED_PROXY_COUNT  = "1" # the load balancer
    DATABASE_NAME        = aws_db_instance.eocalert.db_name
    DATABASE_USER        = aws_db_instance.eocalert.username
    DATABASE_HOST        = aws_db_instance.eocalert.address

    # The load balancer reuses a connection for up to 60 seconds. The app must keep it
    # open for longer, or a visitor sometimes gets an error.
    GUNICORN_CMD_ARGS = "--keep-alive 65"
  }

  # The two secrets: AWS reads them from Secrets Manager when a copy starts. Each has
  # an exact version, so a new one restarts the app.
  secrets = {
    SECRET_KEY        = aws_secretsmanager_secret_version.secret_key
    DATABASE_PASSWORD = aws_secretsmanager_secret_version.database_password
  }

  # What the app and the migrations share.
  container = {
    name        = "eocalert"
    environment = [for name, value in local.settings : { name = name, value = value }]
    secrets     = [for name, secret in local.secrets : { name = name, valueFrom = "${secret.secret_id}:::${secret.version_id}" }]

    # What it prints goes to CloudWatch.
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = "eocalert"
      }
    }
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "eocalert"
  retention_in_days = 30
}

resource "aws_ecs_cluster" "eocalert" {
  name = "eocalert"

  # Don't save what manage.sh's sessions show: it can include people's phone numbers.
  configuration {
    execute_command_configuration {
      logging = "NONE"
    }
  }
}

# --- The app ---

resource "aws_ecs_task_definition" "app" {
  family                   = "eocalert"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc" # the only one Fargate has
  cpu                      = 256      # a quarter of a processor
  memory                   = 512      # MB
  execution_role_arn       = aws_iam_role.start.arn
  task_role_arn            = aws_iam_role.run.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64" # costs less than Intel's
  }

  container_definitions = jsonencode([merge(local.container, {
    image           = "${aws_ecr_repository.images.repository_url}:live"
    portMappings    = [{ containerPort = 8000 }]
    linuxParameters = { initProcessEnabled = true } # cleans up after manage.sh's sessions
  })])

  # Keep the older ones, so AWS can go back to one if a change doesn't start.
  skip_destroy = true
}

# Keeps the copies running, and replaces one that stops.
resource "aws_ecs_service" "eocalert" {
  count = local.app

  name                   = "eocalert"
  cluster                = aws_ecs_cluster.eocalert.id
  task_definition        = aws_ecs_task_definition.app.arn
  launch_type            = "FARGATE"
  desired_count          = local.deployed ? var.desired_count : 0
  enable_execute_command = true # for manage.sh

  # New copies must answer before the old ones stop.
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  # If the new ones don't start, go back to the old ones.
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true # to reach AWS's own services. Nobody can connect to it.
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.eocalert.arn
    container_name   = "eocalert"
    container_port   = 8000
  }
  health_check_grace_period_seconds = 120 # time to start, before it must answer

  # It can't start before the load balancer sends to it, and AWS may read the secrets.
  depends_on = [
    aws_lb_listener.https,
    aws_iam_role_policy_attachment.start,
    aws_iam_role_policy.start_secrets,
    aws_iam_role_policy.run,
  ]
}

# --- The migrations, which deploy.sh runs before it starts a new version ---

resource "aws_ecs_task_definition" "migrate" {
  family                   = "eocalert-migrate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.start.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([merge(local.container, {
    image   = "${aws_ecr_repository.images.repository_url}:next"
    command = ["python", "manage.py", "migrate", "--noinput"]
  })])
}
