# How host, the address people use, reaches the app: AWS's load balancer, with a
# certificate for https. The two DNS records are added by hand: see reminders in
# outputs.tf.

locals {
  # The app waits for the certificate: AWS starts it only behind a working load balancer.
  # While paused, both are removed.
  app = var.certificate_ready && var.running ? 1 : 0
}

# AWS issues it once it finds its DNS record, and renews it by itself.
resource "aws_acm_certificate" "eocalert" {
  domain_name       = var.host
  validation_method = "DNS"

  # With a new host, make the new one before deleting the old one.
  lifecycle {
    create_before_destroy = true
  }
}

# Billed by the hour, even before the first deploy, and AWS can't pause it: so it's
# removed while the install is paused. The next one has a new name for the DNS record.
resource "aws_lb" "eocalert" {
  count = var.running ? 1 : 0

  name            = "eocalert"
  subnets         = aws_subnet.public[*].id
  security_groups = [aws_security_group.load_balancer.id]

  drop_invalid_header_fields = true # don't pass malformed headers on to the app
}

# Where it sends requests: the running copies of the app.
resource "aws_lb_target_group" "eocalert" {
  name        = "eocalert"
  vpc_id      = aws_vpc.eocalert.id
  target_type = "ip"
  protocol    = "HTTP"
  port        = 8000

  # A copy that is stopping gets this many seconds to finish its requests.
  deregistration_delay = 30

  # Is a copy working? The load balancer asks for a page without using host, so
  # EOCAlert refuses it, with a 400. That still shows that it's running, but not that
  # its pages work.
  health_check {
    path              = "/"
    matcher           = "200-499"
    interval          = 15 # seconds
    healthy_threshold = 2  # answers in a row
  }
}

resource "aws_lb_listener" "https" {
  count = local.app

  load_balancer_arn = aws_lb.eocalert[0].arn
  protocol          = "HTTPS"
  port              = 443
  certificate_arn   = aws_acm_certificate.eocalert.arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06" # TLS 1.2 and 1.3 only

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.eocalert.arn
  }
}

# http, sent to https.
resource "aws_lb_listener" "http" {
  count = var.running ? 1 : 0

  load_balancer_arn = aws_lb.eocalert[0].arn
  protocol          = "HTTP"
  port              = 80

  default_action {
    type = "redirect"

    redirect {
      protocol    = "HTTPS"
      port        = "443"
      status_code = "HTTP_301" # permanently
    }
  }
}
