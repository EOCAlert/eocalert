# Where the images go.

resource "aws_ecr_repository" "images" {
  name         = "eocalert"
  force_delete = true # delete it even with images in it: deploy.sh can build them again
}

# Only the 10 newest images stay, so going back still works.
resource "aws_ecr_lifecycle_policy" "images" {
  repository = aws_ecr_repository.images.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the 10 newest"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}
