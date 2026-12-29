#!/usr/bin/env bash
# Pause one install on Google Cloud between tests, so it isn't billed by the hour: the
# app keeps no copy running, the Cloud SQL database (if any) stops, and the load
# balancer's two forwarding rules (if any) are deleted. The data, backups, IP address
# and certificate stay. start.sh turns it back on.
# (In new/ only until every install uses Terraform: it then replaces cloud/gcp/stop.sh.)
#   cloud/gcp/new/stop.sh gcp-stg    # the install in local-terraform/gcp-stg/
# Needs gcloud and Terraform, both signed in. Terraform shows what would change, then
# asks. Any other change waiting in main.tf is applied too.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/gcp/new/_common.sh
. cloud/gcp/new/_common.sh
install="${1:-}"
[ -n "$install" ] || fail "Usage: cloud/gcp/new/stop.sh <install>, such as: cloud/gcp/new/stop.sh gcp-stg"
load_settings "$install"

echo "Pausing $PROJECT_ID ($MODE): until start.sh, people can't use it. (With Neon and a"
echo "domain mapping, it still works, and only starts more slowly on the first visit.)"
echo
[ "$MODE" != prd ] || printf 'WARNING: THIS IS PRODUCTION.\n\n'

# terraform apply: show what would change, ask, then do it.
#   -var   the setting, for this run
run cloud/terraform.sh "$install" apply -var=running=false || fail "It didn't finish: see above."

# Keep it for the next applies: Terraform reads this file by itself.
echo "running = false # set by stop.sh and start.sh" >"local-terraform/$install/running.auto.tfvars"

echo "Done: $PROJECT_ID is paused. Next time: cloud/gcp/new/start.sh $install"
echo "If your team shares local-terraform/, commit running.auto.tfvars: without it, a teammate's apply starts it again."
