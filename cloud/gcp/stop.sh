#!/usr/bin/env bash
# Stop one environment on Google Cloud between tests, so it isn't billed by the
# hour: the app keeps no copy running, and the Cloud SQL instance (if any) stops.
# Nothing is deleted. start.sh turns it back on.
#   cloud/gcp/stop.sh standard-stg   # the standard install (using standard-stg.env)
#   cloud/gcp/stop.sh stg            # staging (using stg.env)
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."

# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings stop.sh "${1:-}" PROJECT_ID REGION DATABASE_SERVICE
check_tools

# What the app does while stopped.
effect="starts more slowly on the first visit"
[ "$DATABASE_SERVICE" != cloud_sql ] || effect="shows an error page, since its database is stopped"

cat <<EOF
EOCAlert stop for $PROJECT_ID, as $account

It will:
  - keep no copy of the app running when nobody uses it
EOF
[ "$DATABASE_SERVICE" != cloud_sql ] || echo "  - stop the Cloud SQL instance eocalert: its data and backups stay"
cat <<EOF

Until cloud/gcp/start.sh $environment, the app $effect.
Nothing is deleted.

EOF

# Production with Cloud SQL: stopping takes the live app down.
if [ "$mode" = prd ] && [ "$DATABASE_SERVICE" = cloud_sql ]; then
  printf 'WARNING: THIS IS PRODUCTION. NOBODY CAN USE EOCALERT UNTIL start.sh.\n\n'
fi
confirm

step "The app: no copy kept running"
# gcloud run services update <service>: change one of the service's settings.
#   --min-instances=0   no copy when unused, so it isn't billed then
#   "$r" "$p"           the region and project
run gcloud run services update eocalert --min-instances=0 "$r" "$p"

if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  step "The Cloud SQL instance eocalert: stopping"
  # gcloud sql instances patch <instance>: change one of the instance's settings.
  #   --activation-policy=NEVER   stopped: only its disk and backups are billed
  #   --quiet                     don't ask to confirm (this script already did)
  #   "$p"                        the project
  run gcloud sql instances patch eocalert --activation-policy=NEVER --quiet "$p"
fi

echo "Done: $PROJECT_ID is stopped. Next time: cloud/gcp/start.sh $environment"
