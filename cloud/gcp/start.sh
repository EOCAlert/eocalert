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

# With load_balancer: whether stop.sh deleted the forwarding rules, leaving the IP
# address that load_balancer.sh made.
# gcloud compute … describe: fails if it doesn't exist.
#   --quiet     never ask, such as to turn on Compute Engine
#   "$r" "$p"   the region and project
lb=""
if [ "$DOMAIN_ROUTING" = load_balancer ] &&
  gcloud compute addresses describe eocalert --quiet "$r" "$p" >/dev/null 2>&1 &&
  ! gcloud compute forwarding-rules describe eocalert-https --quiet "$r" "$p" >/dev/null 2>&1; then
  lb=yes
fi

cat <<EOF
EOCAlert start for $PROJECT_ID, as $account

It will:
EOF
[ "$DATABASE_SERVICE" != cloud_sql ] || echo "  - start the Cloud SQL instance eocalert, which takes a few minutes"
cat <<EOF
  - set the copies of the app always running to $MIN_INSTANCES (MIN_INSTANCES in $settings)
EOF
[ -z "$lb" ] || echo "  - make the load balancer's two forwarding rules again, at the same IP address"
cat <<EOF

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

if [ -n "$lb" ]; then
  step "The load balancer: forwarding rules made again"
  # gcloud compute forwarding-rules create <rule>: the IP address and port that
  # reach the load balancer's proxy, as load_balancer.sh made them. Billed by the hour.
  #   --load-balancing-scheme=EXTERNAL_MANAGED   an external Application Load Balancer
  #   --network                                  the load balancer's network
  #   --address                                  the IP address, kept by stop.sh
  #   --target-https-proxy                       the HTTPS proxy
  #   --target-https-proxy-region                its region
  #   --ports=443                                HTTPS
  #   "$r" "$p"                                  the region and project
  run gcloud compute forwarding-rules create eocalert-https --load-balancing-scheme=EXTERNAL_MANAGED \
    --network=eocalert --address=eocalert --target-https-proxy=eocalert-https \
    --target-https-proxy-region="$REGION" --ports=443 "$r" "$p"

  # The same for HTTP, which redirects to HTTPS.
  #   --target-http-proxy          the HTTP proxy
  #   --target-http-proxy-region   its region
  #   --ports=80                   HTTP
  #   (the other options as above)
  run gcloud compute forwarding-rules create eocalert-http --load-balancing-scheme=EXTERNAL_MANAGED \
    --network=eocalert --address=eocalert --target-http-proxy=eocalert-http \
    --target-http-proxy-region="$REGION" --ports=80 "$r" "$p"
fi

echo "Done: $PROJECT_ID is running again."
