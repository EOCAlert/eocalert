#!/usr/bin/env bash
# Send a new version of EOCAlert to one install on Google Cloud: build the image,
# run the migrations, then start the new version.
# (In new/ only until every install uses Terraform: it then replaces cloud/gcp/deploy.sh.)
#   cloud/gcp/new/deploy.sh gcp-stg    # the install in local-terraform/gcp-stg/
# Needs gcloud and Terraform, both signed in. The image is built on Cloud Build, not
# on this computer. The install's settings come from Terraform: to change one, edit
# its main.tf and run cloud/terraform.sh <install> apply, with no deploy.
#
# Never run two deploys to the same install at once: they share one job
# (eocalert-manage, also used by manage.sh), and the older code could end up on
# the newer database.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/gcp/new/_common.sh
. cloud/gcp/new/_common.sh
install="${1:-}"
[ -n "$install" ] || fail "Usage: cloud/gcp/new/deploy.sh <install>, such as: cloud/gcp/new/deploy.sh gcp-stg"
load_settings "$install"

version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
[ -z "$(git status --porcelain)" ] || version="$version-dirty"
image="$IMAGES:$version"

cat <<EOF
EOCAlert deploy to $PROJECT_ID ($MODE), in $REGION, as $account

It will:
  1. upload this folder and build it on Cloud Build, as version $version
  2. run the migrations on the live database ($DATABASE)
  3. if they succeed, start the new version at $ADDRESS

EOF
confirm

step "Building version $version on Cloud Build (a few minutes)"
# gcloud builds submit: upload this folder (without what .gitignore lists) and build
# the image on Google's servers, with the steps in cloudbuild.yaml. Untracked files
# that .gitignore doesn't list are uploaded too, and kept for 30 days: keep database
# dumps and exports out of this folder. Deploying needs Service Account User on
# eocalert-build (project owners have it).
#   --config                    the steps: build with BuildKit, then store the image
#   --substitutions             the image's name and version, as _IMAGE
#   --region                    build in the region, next to the images
#   --service-account           build as eocalert-build
#   --gcs-source-staging-dir    upload the code to the build storage
#   --gcs-log-dir               keep the build logs there too
#   "$p"                        the project
#   .                           build from this folder
run gcloud builds submit --config=cloud/gcp/cloudbuild.yaml --substitutions=_IMAGE="$image" \
  --region="$REGION" --service-account="$BUILDER" \
  --gcs-source-staging-dir="gs://$BUILDS/source" --gcs-log-dir="gs://$BUILDS/logs" "$p" . ||
  fail "The build failed, so the app wasn't changed."

step "Running the migrations"
# gcloud run jobs update <job>: give the job the new version.
#   --image     the new version
#   "$r" "$p"   the region and project
run gcloud run jobs update eocalert-manage --image="$image" "$r" "$p"

# gcloud run jobs execute <job>: run it now. Its own command is Django's migrate.
#   --wait      until it finishes, and fail if it fails
#   "$r" "$p"   the region and project
run gcloud run jobs execute eocalert-manage --wait "$r" "$p" ||
  fail "The migrations failed, so the new version wasn't started. Any that finished stay applied. Is the database running?"

step "Starting version $version"
# gcloud run services update <service>: start the new version.
#   --image     the new version
#   "$r" "$p"   the region and project
run gcloud run services update eocalert --image="$image" "$r" "$p" ||
  fail "The migrations were applied, but the new version didn't start: the previous one still serves."

# gcloud run services update-traffic <service>: all traffic to the new version,
# even after a rollback.
#   --to-latest     the newest version
#   --format=none   print nothing when it works
#   "$r" "$p"       the region and project
run gcloud run services update-traffic eocalert --to-latest --format=none "$r" "$p"

echo "Done: version $version is live at $ADDRESS"
echo "If there's no admin yet, create the first one: cloud/gcp/new/manage.sh $install createsuperuser"
