#!/usr/bin/env bash
# Run a Django management command against one environment's database on Google
# Cloud, from this computer, with the code that's live there.
#   cloud/gcp/manage.sh prd createsuperuser
#   cloud/gcp/manage.sh stg showmigrations
# Reads cloud/gcp/<environment>.env. Needs gcloud, signed in, and Docker running.
#
# It runs the image Cloud Run is serving right now, never this folder's code, so a
# change that isn't deployed yet can't touch the cloud's database. The two secrets
# are read from Secret Manager into this script only, and passed to Docker by
# name, so they never appear in a command line or on screen. Questions, such as
# createsuperuser's, are asked here as usual.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DOCKER_CLI_HINTS=false

usage() {
  echo "Usage: cloud/gcp/manage.sh stg|prd <command> [arguments], such as:" >&2
  echo "  cloud/gcp/manage.sh prd createsuperuser" >&2
  exit 1
}
environment="${1:-}"
case "$environment" in
  stg | prd) ;;
  *) usage ;;
esac
shift
[ "$#" -gt 0 ] || usage
settings="cloud/gcp/$environment.env"
[ -f "$settings" ] || usage
PROJECT=""
REGION=""
DATABASE_HOST=""
DATABASE_USER=""
LANGUAGE_CODE=""
TIME_ZONE=""
# shellcheck source=/dev/null
. "$settings"
for name in PROJECT REGION DATABASE_HOST DATABASE_USER LANGUAGE_CODE TIME_ZONE; do
  if [ -z "${!name}" ]; then
    echo "Set $name in $settings (see $environment.env.example)." >&2
    exit 1
  fi
done
# The same guard as setup.sh and deploy.sh.
case "$PROJECT" in
  *eocalert*-"$environment") ;;
  *)
    echo "$PROJECT doesn't look like EOCAlert's $environment project: its ID must" >&2
    echo "contain \"eocalert\" and end in -$environment. Check $settings." >&2
    exit 1
    ;;
esac

p="--project=$PROJECT"
r="--region=$REGION"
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

# The image that's live now, by its fingerprint.
if ! image="$(gcloud run services describe eocalert \
  --format='value(spec.template.spec.containers[0].image)' "$r" "$p")" || [ -z "$image" ]; then
  echo "EOCAlert isn't deployed in $PROJECT yet: run cloud/gcp/deploy.sh $environment first." >&2
  exit 1
fi
if ! number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"; then
  echo "Couldn't read $PROJECT: check the project ID in $settings." >&2
  exit 1
fi

cat <<EOF
EOCAlert command for $PROJECT, as $account:

  python manage.py $*

It runs on this computer, with the code that's live ($image),
against the $environment database ($DATABASE_HOST).

EOF
read -r -p "Continue? (y/N) " answer
if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
  echo "Stopped. Nothing was changed."
  exit 1
fi
echo

# The secrets, read into this script only.
read_secret() {
  gcloud secrets versions access latest --secret="$1" "$p"
}
if ! SECRET_KEY="$(read_secret secret-key)" ||
  ! DATABASE_PASSWORD="$(read_secret database-password)"; then
  echo "Couldn't read the secrets: run cloud/gcp/setup.sh $environment first." >&2
  exit 1
fi
export SECRET_KEY DATABASE_PASSWORD

# A terminal for questions, but not when there's none.
tty_flag=""
if [ -t 0 ]; then tty_flag="-t"; fi

# Google's servers use linux/amd64, so on an Apple Mac Docker imitates it, which
# is slower but runs exactly the live image. Everything else is passed by value;
# the secrets only by name, from this script's environment.
printf '$ docker run … %s python manage.py %s\n\n' "$image" "$*"
docker run --rm -i $tty_flag --platform linux/amd64 \
  -e APP_ENV="$environment" \
  -e ALLOWED_HOSTS="eocalert-$number.$REGION.run.app" \
  -e TRUSTED_PROXY_COUNT=1 \
  -e DATABASE_NAME=eocalert \
  -e DATABASE_USER="$DATABASE_USER" \
  -e DATABASE_HOST="$DATABASE_HOST" \
  -e LANGUAGE_CODE="$LANGUAGE_CODE" \
  -e TIME_ZONE="$TIME_ZONE" \
  -e SECRET_KEY -e DATABASE_PASSWORD \
  "$image" python manage.py "$@"
