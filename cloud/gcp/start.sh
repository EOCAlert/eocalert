#!/usr/bin/env bash
# Turn one environment on Google Cloud back on after stop.sh: the Cloud SQL
# instance (if any) starts first, then the app keeps MIN_INSTANCES copies running
# again. It runs the version already deployed: after code changes, use deploy.sh.
#   cloud/gcp/start.sh standard-stg   # the standard install (using standard-stg.env)
#   cloud/gcp/start.sh stg            # staging (using stg.env)
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."

# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings start.sh "${1:-}" PROJECT_ID REGION DATABASE_SERVICE
check_tools

cat <<EOF
EOCAlert start for $PROJECT_ID, as $account

It will:
EOF
[ "$DATABASE_SERVICE" != cloud_sql ] || echo "  - start the Cloud SQL instance eocalert, which takes a few minutes"
cat <<EOF
  - set the copies of the app always running to $MIN_INSTANCES (MIN_INSTANCES in $settings)

It runs the version already deployed, with no new build.

EOF
confirm

if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  step "The Cloud SQL instance eocalert: starting"
  # gcloud sql instances patch <instance>: change one of the instance's settings.
  # gcloud waits until the instance is running.
  #   --activation-policy=ALWAYS   running
  #   --quiet                      don't ask to confirm (this script already did)
  #   "$p"                         the project
  run gcloud sql instances patch eocalert --activation-policy=ALWAYS --quiet "$p"
fi

step "The app: always running copies set to $MIN_INSTANCES"
# gcloud run services update <service>: change one of the service's settings.
#   --min-instances   the fewest copies, from the settings file
#   "$r" "$p"         the region and project
run gcloud run services update eocalert --min-instances="$MIN_INSTANCES" "$r" "$p"

echo "Done: $PROJECT_ID is running again."
