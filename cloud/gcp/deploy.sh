#!/usr/bin/env bash
# Send a new version of EOCAlert to one environment on Google Cloud: build the
# image, run the migrations, then start the new version.
#   cloud/gcp/deploy.sh stg     try it on staging first
#   cloud/gcp/deploy.sh prd
# Reads cloud/gcp/<environment>.env. Needs gcloud, signed in, and Docker running.
# Run setup.sh once before the first deploy.
#
# Never run two deploys to the same environment at once: they share one
# migration job, and the older code could end up on the newer database.
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings deploy.sh "${1:-}" PROJECT REGION DATABASE DATABASE_HOST DATABASE_USER \
  LANGUAGE_CODE TIME_ZONE
check_tools docker

service=eocalert
job=eocalert-migrate
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
registry="$REGION-docker.pkg.dev"
version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
changes="$(git status --porcelain)"
[ -z "$changes" ] || version="$version-dirty"
image="$registry/$PROJECT/eocalert/eocalert:$version"
number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')" ||
  fail "Couldn't read $PROJECT: check the project ID in $settings."
# Cloud Run's own address, known before the first deploy.
run_host="$service-$number.$REGION.run.app"
hosts="$run_host${HOST:+,$HOST}"
origins="https://$run_host${HOST:+,https://$HOST}"

cat <<EOF
EOCAlert deploy to $PROJECT, in $REGION, as $account

It will:
  1. build the image from this folder, as version $version, and upload it
  2. run the migrations on the $environment database ($DATABASE_HOST)
  3. if they succeed, start the new version at https://${HOST:-$run_host}

EOF
branch="$(git branch --show-current)"
[ "$branch" = main ] || printf 'WARNING: DEPLOYING FROM BRANCH %s, NOT MAIN.\n\n' "${branch:-(none)}"
[ -z "$changes" ] || printf "WARNING: THIS FOLDER HAS UNCOMMITTED CHANGES. THEY'LL BE DEPLOYED TOO.\n\n"
confirm

# The app's settings, the same for the migrations and the service. The secrets come
# from Secret Manager instead. A file, because some values contain commas.
settings_file="$(mktemp)"
trap 'rm -f "$settings_file"' EXIT
cat >"$settings_file" <<EOF
APP_ENV: "$environment"
ALLOWED_HOSTS: "$hosts"
CSRF_TRUSTED_ORIGINS: "$origins"
TRUSTED_PROXY_COUNT: "1"
DATABASE_NAME: "eocalert"
DATABASE_USER: "$DATABASE_USER"
DATABASE_HOST: "$DATABASE_HOST"
LANGUAGE_CODE: "$LANGUAGE_CODE"
TIME_ZONE: "$TIME_ZONE"
HSTS_SECONDS: "${HSTS_SECONDS:-3600}"
EOF

# Each secret's newest version by number, so every copy of the service uses the
# same one: a new version takes effect at the next deploy.
newest() {
  gcloud secrets versions list "$1" --filter=state:ENABLED --sort-by=~createTime \
    --limit=1 --format='value(name.basename())' "$p"
}
key_version="$(newest secret-key)"
password_version="$(newest database-password)"
[ -n "$key_version" ] && [ -n "$password_version" ] ||
  fail "Couldn't find the secrets: run cloud/gcp/setup.sh $environment, or add a version in Secret Manager."
secrets="SECRET_KEY=secret-key:$key_version,DATABASE_PASSWORD=database-password:$password_version"

step "Building version $version for Google's servers, and uploading it"
echo "On an Apple Mac this can take 5 to 15 minutes."
run gcloud auth configure-docker "$registry" --quiet
# No attestation, so each upload counts as one image in the cleanup policy.
run docker buildx build --platform linux/amd64 --provenance=false --sbom=false \
  --tag "$image" --push .

step "Running the migrations"
run gcloud run jobs deploy "$job" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --command=python --args=manage.py,migrate,--noinput \
  --tasks=1 --max-retries=0 --task-timeout=10m "$r" "$p"
run gcloud run jobs execute "$job" --wait "$r" "$p" ||
  fail "The migrations failed, so the new version wasn't started. Any that finished stay applied."

step "Starting version $version"
# Public, since EOCAlert does its own sign-in. Scales to zero, and to 2 copies at most.
run gcloud run deploy "$service" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --no-invoker-iam-check --min-instances=0 --max-instances=2 \
  --cpu=1 --memory=512Mi --cpu-boost "$r" "$p" ||
  fail "The migrations were applied, but the new version didn't start: the previous one still serves."
# All traffic to the new version, even after a rollback.
run gcloud run services update-traffic "$service" --to-latest --format=none "$r" "$p"

echo "Done: version $version is live at https://${HOST:-$run_host}"
