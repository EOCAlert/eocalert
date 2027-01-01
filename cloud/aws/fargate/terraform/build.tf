# CodeBuild, which builds the image on AWS's servers. deploy.sh uploads the code and
# starts it, and the steps are in cloud/aws/fargate/buildspec.yml.

resource "aws_codebuild_project" "eocalert" {
  name          = "eocalert"
  service_role  = aws_iam_role.build.arn
  build_timeout = 30 # minutes

  source {
    type      = "S3"
    location  = "${aws_s3_bucket.builds.bucket}/source.zip"
    buildspec = "cloud/aws/fargate/buildspec.yml"
  }

  environment {
    type            = "ARM_CONTAINER" # the same kind of processor as the app
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux-aarch64-standard:4.0"
    privileged_mode = true # building an image needs it

    environment_variable {
      name  = "IMAGES"
      value = aws_ecr_repository.images.repository_url
    }
  }

  # The result is the image, not a file.
  artifacts {
    type = "NO_ARTIFACTS"
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.build.name
    }
  }
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "eocalert-build"
  retention_in_days = 30
}
