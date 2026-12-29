#!/usr/bin/env bash
# Turn one install on Google Cloud back on after stop.sh, at the same IP address. It
# runs the version already deployed: after code changes, use deploy.sh.
# (In new/ only until every install uses Terraform: it then replaces cloud/gcp/start.sh.)
#   cloud/gcp/new/start.sh gcp-stg    # the install in local-terraform/gcp-stg/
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
[ -n "$install" ] || fail "Usage: cloud/gcp/new/start.sh <install>, such as: cloud/gcp/new/start.sh gcp-stg"
load_settings "$install"

echo "Starting $PROJECT_ID ($MODE), which can take 10 minutes with Cloud SQL."
echo

# terraform apply: show what would change, ask, then do it.
#   -var   the setting, for this run
run cloud/terraform.sh "$install" apply -var=running=true || fail "It didn't finish: see above."

# Keep it for the next applies: Terraform reads this file by itself.
echo "running = true # set by stop.sh and start.sh" >"local-terraform/$install/running.auto.tfvars"

echo "Done: $PROJECT_ID is running again, at $ADDRESS"
echo "If your team shares local-terraform/, commit running.auto.tfvars."
