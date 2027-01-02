#!/usr/bin/env bash
# Turn one install on AWS Fargate back on after stop.sh. It runs the version already
# deployed: after code changes, use deploy.sh.
#   cloud/aws/fargate/start.sh aws-fargate-stg    # the install in local-terraform/aws-fargate-stg/
# Needs aws, signed in, and Terraform. Terraform shows what would change, then asks. Any
# other change waiting in main.tf is applied too.
#
# The load balancer gets a new name each time: change one DNS record after, as it says.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/aws/fargate/_common.sh
. cloud/aws/fargate/_common.sh
install="${1:-}"
[ -n "$install" ] || fail "Usage: cloud/aws/fargate/start.sh <install>, such as: cloud/aws/fargate/start.sh aws-fargate-stg"
load_settings "$install"

echo "Starting $install ($MODE), which can take 10 minutes."
echo

step "Starting the database"
# This comes first because Terraform can't change a stopped database, and a change to it
# may be waiting in main.tf. If Terraform says it's still starting, run start.sh again.
#
# aws rds start-db-instance: start it, without waiting.
#   --db-instance-identifier   the database
#   --query, --output text     give back only its state
#   "$p" "$r"                  the account and region
run aws rds start-db-instance --db-instance-identifier eocalert \
  --query DBInstance.DBInstanceStatus --output text "$p" "$r" ||
  echo "If it's already running or starting, that's fine."

step "Making the load balancer and the app"
# terraform apply: show what would change, ask, then do it.
#   -var   the setting, for this run
run cloud/terraform.sh "$install" apply -var=running=true ||
  fail "It didn't finish: see above. The database is on: run start.sh again, or stop.sh."

# Keep it for the next applies: Terraform reads this file by itself.
echo "running = true # set by stop.sh and start.sh" >"local-terraform/$install/running.auto.tfvars"

step "Waiting for the database"
# aws rds wait db-instance-available: wait until it's running, for 30 minutes at most.
#   --db-instance-identifier   the database
#   "$p" "$r"                  the account and region
run aws rds wait db-instance-available --db-instance-identifier eocalert "$p" "$r" ||
  fail "The database didn't start in 30 minutes."

echo "Done: $install is running again. The load balancer has a new name: at your DNS provider, change"
echo "the first record to the one under reminders, above. A few minutes later, people can use $ADDRESS"
echo "If your team shares local-terraform/, commit running.auto.tfvars."
