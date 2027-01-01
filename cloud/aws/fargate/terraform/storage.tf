# Where the images and the uploaded code go.

resource "aws_ecr_repository" "images" {
  name         = "eocalert"
  force_delete = true # delete it even with images in it: deploy.sh can build them again
}

# Only the 10 newest images stay, so going back still works, and always the one people
# use, "live". AWS follows the first rule that matches an image, so the second one can't
# delete it.
resource "aws_ecr_lifecycle_policy" "images" {
  repository = aws_ecr_repository.images.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep live"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["live"]
          countType      = "imageCountMoreThan"
          countNumber    = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the 10 newest"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = { type = "expire" }
      },
    ]
  })
}

# deploy.sh uploads the code here, for CodeBuild. AWS adds an ending to the name, since no
# two buckets in the world can share one. (AWS makes every new bucket private and encrypted.)
resource "aws_s3_bucket" "builds" {
  bucket_prefix = "eocalert-builds-"
  force_destroy = true # delete it even with code in it
}

# The code goes after 30 days, so a file uploaded by mistake doesn't stay.
resource "aws_s3_bucket_lifecycle_configuration" "builds" {
  bucket = aws_s3_bucket.builds.id

  rule {
    id     = "delete-old"
    status = "Enabled"
    filter {} # every file

    expiration {
      days = 30
    }
  }
}
