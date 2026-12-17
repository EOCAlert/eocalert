#!/usr/bin/env bash
# Send a new version of EOCAlert to one environment on Google Cloud: build the
# image, run the migrations, then start the new version.
#   cloud/gcp/deploy.sh stg     try it on staging first
#   cloud/gcp/deploy.sh prd
# Reads cloud/gcp/<environment>.env. Run setup.sh once before the first deploy.
# Needs gcloud, signed in, and Docker running.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DOCKER_CLI_HINTS=false

usage() {
  echo "Usage: cloud/gcp/deploy.sh stg|prd, with cloud/gcp/<environment>.env filled in." >&2
  exit 1
}
environment="${1:-}"
case "$environment" in
  stg | prd) ;;
  *) usage ;;
esac
settings="cloud/gcp/$environment.env"
[ -f "$settings" ] || usage
PROJECT=""
REGION=""
DATABASE=""
DATABASE_HOST=""
DATABASE_USER=""
LANGUAGE_CODE=""
TIME_ZONE=""
HOST=""
# shellcheck source=/dev/null
. "$settings"
for name in PROJECT REGION DATABASE DATABASE_HOST DATABASE_USER LANGUAGE_CODE TIME_ZONE; do
  if [ -z "${!name}" ]; then
    echo "Set $name in $settings (see $environment.env.example)." >&2
    exit 1
  fi
done
if [ "$DATABASE" != neon ]; then
  echo "DATABASE=$DATABASE in $settings isn't supported yet: only neon. Cloud SQL comes later." >&2
  exit 1
fi
case "$DATABASE_HOST" in
  *-pooler*)
    echo "DATABASE_HOST in $settings is Neon's pooled address: use the direct one, without -pooler." >&2
    exit 1
    ;;
esac
# Only the letters, digits, dots and hyphens of an address: anything else, such as
# a comma or *, could let other addresses through Django's checks. A leading dot
# would let in every address under the domain.
case "$HOST" in
  *[!A-Za-z0-9.-]* | .* | *. | -* | *- | *..*)
    echo "HOST in $settings must be a name only, such as eocalert.yourmunicipality.ca," >&2
    echo "without https:// or a slash." >&2
    exit 1
    ;;
esac
# The values go into a settings file for Cloud Run, where these would break it.
for name in PROJECT REGION DATABASE_HOST DATABASE_USER LANGUAGE_CODE TIME_ZONE HOST; do
  case "${!name}" in
    *'"'* | *\\* | *"'"*)
      echo "$name in $settings can't contain quotes or backslashes." >&2
      exit 1
      ;;
  esac
done
# The same guard as setup.sh: the project must be named for EOCAlert and for
# this environment, so a copied settings file can't send staging to production.
case "$PROJECT" in
  *eocalert*-"$environment") ;;
  *)
    echo "$PROJECT doesn't look like EOCAlert's $environment project: its ID must" >&2
    echo "contain \"eocalert\" and end in -$environment. Check $settings." >&2
    exit 1
    ;;
esac

# Every command names its project and region: never gcloud's default project.
p="--project=$PROJECT"
r="--region=$REGION"
step() { printf '== %s\n' "$*"; }
done_step() { printf '%s\n\n' "$*"; }
# Shows a command, runs it, then leaves a blank line. Secrets never appear in a
# command line.
run() {
  printf '$ %s\n' "$*"
  local status=0
  "$@" || status=$?
  echo
  return "$status"
}

if ! command -v gcloud >/dev/null; then
  echo "Install gcloud first: see the book, Chapter 27." >&2
  exit 1
fi
if ! command -v docker >/dev/null || ! docker info >/dev/null 2>&1; then
  echo "Docker isn't running: start Docker Desktop, then run this again." >&2
  exit 1
fi
account="$(gcloud config get account 2>/dev/null)"
if [ -z "$account" ]; then
  echo "Sign in first: gcloud auth login" >&2
  exit 1
fi

# The names everything is known by.
service=eocalert
job=eocalert-migrate
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
registry="$REGION-docker.pkg.dev"
version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
changes="$(git status --porcelain)"
if [ -n "$changes" ]; then
  if [ "$environment" = prd ]; then
    echo "This folder has changes that aren't committed. Commit them first: production" >&2
    echo "only runs code that's in git, so every version can be found again." >&2
    exit 1
  fi
  # The name says it isn't exactly that commit.
  version="$version-dirty"
fi
image="$registry/$PROJECT/eocalert/eocalert:$version"
if ! number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"; then
  echo "Couldn't read $PROJECT: check the project ID in $settings." >&2
  exit 1
fi
# Cloud Run's own address for the service, known before the first deploy.
run_host="$service-$number.$REGION.run.app"
hosts="$run_host"
origins="https://$run_host"
if [ -n "$HOST" ]; then
  hosts="$hosts,$HOST"
  origins="$origins,https://$HOST"
fi

cat <<EOF
EOCAlert deploy to $PROJECT, in $REGION, as $account

It will:
  1. build the image from this folder, as version $version, and upload it
  2. run the migrations on the $environment database ($DATABASE_HOST)
  3. if they succeed, start the new version at https://${HOST:-$run_host}

If the migrations fail, it stops, and the running version isn't touched.

EOF
if [ -n "$changes" ]; then
  echo "Note: this folder has changes that aren't committed. They'll be deployed too."
  echo
fi
read -r -p "Continue? (y/N) " answer
if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
  echo "Stopped. Nothing was changed."
  exit 1
fi
echo

# The settings the app reads, the same for the migrations and the service. None
# are secret: the two secrets come from Secret Manager. Written to a temporary
# file, because some values contain commas.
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
EOF

# Each secret's newest version, by number. With "latest", Cloud Run would look it
# up each time a copy starts, so after a change two copies could use different
# keys. With the number, a change takes effect at the next deploy, for every copy.
newest_version() {
  local found
  found="$(gcloud secrets versions list "$1" --filter=state:ENABLED --sort-by=~createTime \
    --limit=1 --format='value(name.basename())' "$p")" || return 1
  [ -n "$found" ] || return 1
  echo "$found"
}
if ! key_version="$(newest_version secret-key)" ||
  ! password_version="$(newest_version database-password)"; then
  echo "Couldn't find the secrets in $PROJECT: run cloud/gcp/setup.sh $environment first." >&2
  exit 1
fi
secrets="SECRET_KEY=secret-key:$key_version,DATABASE_PASSWORD=database-password:$password_version"

step "Letting Docker upload to $registry"
run gcloud auth configure-docker "$registry" --quiet
done_step "Ready."

step "Building version $version for Google's servers, and uploading it"
echo "On an Apple Mac this imitates Google's kind of processor, so it can take 5 to 15 minutes."
echo
# linux/amd64: Google's servers. No attestation, so each upload counts as one
# image in the cleanup policy.
run docker buildx build --platform linux/amd64 --provenance=false --sbom=false \
  --tag "$image" --push .
# From here on, the image is named by its fingerprint (sha256), which always means
# exactly this build, as Google reports it back.
if ! digest="$(gcloud artifacts docker images describe "$image" \
  --format='value(image_summary.digest)' "$p")" || [ -z "$digest" ]; then
  echo "Couldn't find the uploaded image $image." >&2
  exit 1
fi
image="$registry/$PROJECT/eocalert/eocalert@$digest"
echo "Its fingerprint: $digest"
echo
done_step "Uploaded."

step "Running the migrations"
run gcloud run jobs deploy "$job" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --command=python --args=manage.py,migrate,--noinput \
  --tasks=1 --max-retries=0 --task-timeout=10m "$r" "$p"
printf '$ %s\n' "gcloud run jobs execute $job --wait $r $p"
if ! execution="$(gcloud run jobs execute "$job" --wait --format='value(metadata.name)' "$r" "$p")"; then
  echo
  echo "The migrations failed, so the new version wasn't started. Their log:" >&2
  echo "  gcloud logging read 'resource.type=cloud_run_job AND resource.labels.job_name=$job' --limit=50 $p" >&2
  exit 1
fi
echo "Finished: ${execution:-the migrations}"
echo
# The job is shared, so a deploy started at the same moment could have switched it
# to its own image. Check that this run used this version.
used=""
if [ -n "$execution" ]; then
  used="$(gcloud run jobs executions describe "$execution" \
    --format='value(spec.template.spec.containers[0].image)' "$r" "$p" 2>/dev/null || true)"
fi
if [ -z "$used" ]; then
  echo "Couldn't check which image the migrations used: make sure no other deploy ran."
  echo
elif [ "$used" != "$image" ]; then
  echo "The migrations ran another version's image ($used), probably because another" >&2
  echo "deploy started at the same time. The new version wasn't started. Run this again" >&2
  echo "once the other deploy has finished." >&2
  exit 1
fi
done_step "Migrated."

step "Starting version $version"
# Public, because EOCAlert does its own sign-in. Scales to zero when unused, and
# never to more than 2 copies, which keeps costs in check.
if ! run gcloud run deploy "$service" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --no-invoker-iam-check --min-instances=0 --max-instances=2 \
  --cpu=1 --memory=512Mi --cpu-boost "$r" "$p"; then
  echo "The migrations were applied, but version $version didn't start. The previous" >&2
  echo "version is still serving, on the migrated database: fine as long as every" >&2
  echo "migration still works with it (see the book, Chapter 32). Fix the problem shown" >&2
  echo "above, then run this again." >&2
  exit 1
fi
done_step "Running."

echo "Done: version $version is live at https://${HOST:-$run_host}"
if [ -n "$HOST" ]; then
  echo "Also at Google's own address: https://$run_host"
fi
