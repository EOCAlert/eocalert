# The four accounts EOCAlert uses (AWS calls them roles), each with only the
# permissions it needs. A role has no password or key: "assume" says which AWS
# service may use it.

data "aws_iam_policy_document" "assume" {
  for_each = toset(["ecs-tasks", "codebuild", "scheduler"])

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.value}.amazonaws.com"]
    }
  }
}

# --- Start the app: AWS uses this one before the app runs ---

resource "aws_iam_role" "start" {
  name               = "eocalert-start"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs-tasks"].json
}

# AWS's own list for this: get the image, and write the logs.
resource "aws_iam_role_policy_attachment" "start" {
  role       = aws_iam_role.start.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Read the two secrets, and no others.
data "aws_iam_policy_document" "start_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = values(aws_secretsmanager_secret.secrets)[*].arn
  }
}

resource "aws_iam_role_policy" "start_secrets" {
  name   = "read-secrets"
  role   = aws_iam_role.start.id
  policy = data.aws_iam_policy_document.start_secrets.json
}

# --- Run the app: what EOCAlert itself may do ---

resource "aws_iam_role" "run" {
  name               = "eocalert-run"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs-tasks"].json
}

# Only open the sessions manage.sh uses.
data "aws_iam_policy_document" "run" {
  statement {
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"] # these can't be limited further
  }
}

resource "aws_iam_role_policy" "run" {
  name   = "sessions"
  role   = aws_iam_role.run.id
  policy = data.aws_iam_policy_document.run.json
}

# --- Build the image ---

resource "aws_iam_role" "build" {
  name               = "eocalert-build"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

data "aws_iam_policy_document" "build" {
  # Read the uploaded code.
  statement {
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:GetBucketAcl", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.builds.arn, "${aws_s3_bucket.builds.arn}/*"]
  }

  # Add images to the image storage and move their labels, even "live", but not delete them.
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [aws_ecr_repository.images.arn]
  }

  # Sign in to the image storage.
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this can't be limited further
  }

  # Write the build's lines to CloudWatch.
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.build.arn}:*"]
  }
}

resource "aws_iam_role_policy" "build" {
  name   = "build"
  role   = aws_iam_role.build.id
  policy = data.aws_iam_policy_document.build.json
}

# --- Keep the database stopped while paused ---

resource "aws_iam_role" "pause" {
  name               = "eocalert-pause"
  assume_role_policy = data.aws_iam_policy_document.assume["scheduler"].json
}

# Only stop this database.
data "aws_iam_policy_document" "pause" {
  statement {
    actions   = ["rds:StopDBInstance"]
    resources = [aws_db_instance.eocalert.arn]
  }
}

resource "aws_iam_role_policy" "pause" {
  name   = "stop-database"
  role   = aws_iam_role.pause.id
  policy = data.aws_iam_policy_document.pause.json
}
