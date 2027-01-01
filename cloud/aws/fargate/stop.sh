#!/usr/bin/env bash
# Pause one install on AWS Fargate between tests, so it isn't billed by the hour: the
# app and the load balancer are removed, and the database stops. The data, backups,
# images and certificate stay, and storage is still billed. start.sh turns it back on.
#   cloud/aws/fargate/stop.sh aws-fargate-stg    # the install in local-terraform/aws-fargate-stg/
# Needs aws, signed in, and Terraform. Terraform shows what would change, then asks. Any
# other change waiting in main.tf is applied too.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/aws/fargate/_common.sh
. cloud/aws/fargate/_common.sh
install="${1:-}"
[ -n "$install" ] || fail "Usage: cloud/aws/fargate/stop.sh <install>, such as: cloud/aws/fargate/stop.sh aws-fargate-stg"
load_settings "$install"

echo "Pausing $install ($MODE): until start.sh, people can't use it. After start.sh, one"
echo "DNS record needs a change, because the new load balancer has a new name."
echo
[ "$MODE" != prd ] || printf 'WARNING: THIS IS PRODUCTION.\n\n'

step "Removing the app and the load balancer"
# terraform apply: show what would change, ask, then do it.
#   -var   the setting, for this run
run cloud/terraform.sh "$install" apply -var=running=false || fail "It didn't finish: see above."

# Keep it for the next applies: Terraform reads this file by itself.
echo "running = false # set by stop.sh and start.sh" >"local-terraform/$install/running.auto.tfvars"

step "Stopping the database"
# aws rds stop-db-instance: stop it, and keep its data. (Terraform can't start one again,
# so the scripts do both: https://github.com/hashicorp/terraform-provider-aws/issues/40785)
#   --db-instance-identifier   the database
#   --query, --output text     give back only its state
#   "$p" "$r"                  the account and region
run aws rds stop-db-instance --db-instance-identifier eocalert \
  --query DBInstance.DBInstanceStatus --output text "$p" "$r" ||
  echo "If it's already stopped, that's fine. If not, AWS tries again every day at 09:00 UTC."

echo "Done: $install is paused. The database takes a few minutes to stop: wait for that before the next"
echo "  cloud/aws/fargate/start.sh $install"
echo "If your team shares local-terraform/, commit running.auto.tfvars: without it, a teammate's apply undoes the pause."
