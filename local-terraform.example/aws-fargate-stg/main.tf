# One EOCAlert install on AWS, with Fargate: its settings, and where its state is kept.
# (No passwords or keys here: they go in Secrets Manager.)
#
# To start (use your own names in place of aws-fargate-stg and laval-eocalert-aws-fargate-stg):
#   1. Copy the local-terraform.example folder, and name the copy local-terraform.
#   2. Name this folder for your install, ending in -stg (staging) or -prd
#      (production), and fill in the settings below. For more installs, copy it.
#      Each install needs its own AWS account and its own bucket for the state: with
#      another install's bucket, Terraform would change that install instead.
#   3. Create the AWS account, and a way to sign in to it from this computer:
#      aws configure sso --profile aws-fargate-stg
#   4. Sign in, now and each time it expires: aws sso login --profile aws-fargate-stg
#   5. Check that AWS lets your account build images, with the first command below. A new
#      account can start at 0.0: if so, ask for 1 with the second, which can take days.
#   6. Create the bucket for the state, with the two commands below.
#   7. cloud/terraform.sh aws-fargate-stg init    # once: downloads what Terraform needs
#      cloud/terraform.sh aws-fargate-stg plan    # shows what would change
#      cloud/terraform.sh aws-fargate-stg apply   # makes it, except the app
#   8. Do what apply's reminders say: add two DNS records, wait for the certificate, set
#      certificate_ready = true below, and apply again, which makes the app.
#   9. cloud/aws/fargate/deploy.sh aws-fargate-stg    # sends EOCAlert to it
#  10. Delete these instructions from your copy, down to "To pause it". They stay here,
#      in local-terraform.example/, for the next install.
#
# To save your settings and share them with your team, make local-terraform its own
# private Git repo. EOCAlert's own repo ignores it, so pulling a new version leaves it alone.
#
# How many images your account can build at once, and how to ask for 1:
#   aws service-quotas get-service-quota --service-code codebuild --quota-code L-5ED1D25B --query Quota.Value --region ca-central-1 --profile aws-fargate-stg
#   aws service-quotas request-service-quota-increase --service-code codebuild --quota-code L-5ED1D25B --desired-value 1 --region ca-central-1 --profile aws-fargate-stg
# --service-code, --quota-code: which limit (builds on CodeBuild's small ARM computers).
# --query: show only the number.
# --desired-value: the limit to ask for.
# --region, --profile: where, and which AWS account.
#
# The bucket for the state, made once, before the first init:
#   aws s3api create-bucket --bucket laval-eocalert-aws-fargate-stg-terraform --create-bucket-configuration LocationConstraint=ca-central-1 --region ca-central-1 --profile aws-fargate-stg
#   aws s3api put-bucket-versioning --bucket laval-eocalert-aws-fargate-stg-terraform --versioning-configuration Status=Enabled --profile aws-fargate-stg
# --create-bucket-configuration, --region: where the bucket is.
# --versioning-configuration: keep older copies of the state, in case one is damaged.
# --profile: which AWS account.
# (AWS makes every new bucket private and encrypted.)
#
# To pause it between tests, so it isn't billed by the hour: cloud/aws/fargate/stop.sh aws-fargate-stg
# To start it again: cloud/aws/fargate/start.sh aws-fargate-stg
# Then change one DNS record, as it says.

terraform {
  # The state: Terraform's record of what it made. Use your own bucket's name, region
  # and profile. (Terraform can't read the settings below here.)
  backend "s3" {
    bucket       = "laval-eocalert-aws-fargate-stg-terraform"
    key          = "terraform.tfstate" # the state's file name in the bucket
    region       = "ca-central-1"
    profile      = "aws-fargate-stg"
    use_lockfile = true # only one person can change the install at a time
  }
}

locals {
  # The AWS profile you sign in with.
  profile = "aws-fargate-stg"
}

provider "aws" {
  profile = local.profile

  # Region for everything in the install.
  #   "ca-central-1"   # Montréal area, keeps the data in Canada
  region = "ca-central-1"

  # The AWS account's number. Terraform refuses to run on any other account.
  allowed_account_ids = ["123456789012"]
}

# false while this install is paused. stop.sh and start.sh set it, in running.auto.tfvars.
variable "running" {
  type    = bool
  default = true
}

module "eocalert" {
  # Which cloud this install runs on: the folder with that cloud's Terraform code.
  source = "../../cloud/aws/fargate/terraform"

  profile = local.profile

  # The mode.
  #   "stg"   # staging, to try things
  #   "prd"   # production
  mode = "stg"

  # The address people use, without https://. It needs two DNS records, which apply shows.
  # Use a name in front of your domain: most DNS providers can't add these to the domain itself.
  host = "eocalert-stg.yourmunicipality.ca"

  # Whether AWS has issued the certificate for host. Leave it false for the first apply,
  # and change it to true when the reminders say so.
  certificate_ready = false

  # Leave this as it is: stop.sh and start.sh set it, in running.auto.tfvars.
  running = var.running

  # How many copies of the app run, all the time. Each is billed.
  #   1   # AWS replaces it if it stops, which takes a minute or two
  #   2   # in two data centers, so people don't notice if one stops
  desired_count = 1

  # The database size.
  #   "db.t4g.micro"   # 2 shared CPUs, 1 GB of memory
  #   "db.t4g.small"   # 2 shared CPUs, 2 GB of memory
  database_tier = "db.t4g.micro"

  # The weekly hour when AWS may restart the database for updates, every few months, in
  # UTC. Choose a time when your IT team is at work: they can put an update off if an
  # emergency has started, and see that the database comes back. It can't overlap the
  # nightly backup, 07:00 to 08:00 UTC.
  #   "tue:15:00-tue:16:00"   # Tuesday, 10 to 11 a.m. Eastern (11 to noon in summer)
  database_maintenance_window = "tue:15:00-tue:16:00"

  # Before taking an install down for good, remove the # and apply: until then, the
  # database can't be deleted.
  # database_deletion_protection = false

  # For a new Django signing key, remove the # and apply. It signs everyone out. For
  # another one later, raise the number by 1.
  # secret_key_version = 2

  # For a new database password, remove the # and apply. For another one later, raise
  # the number by 1.
  # database_password_version = 2
}

# What the scripts in cloud/aws/fargate/ read.
output "settings" {
  value = module.eocalert.settings
}

# What is left to do by hand, if anything.
output "reminders" {
  value = module.eocalert.reminders
}
