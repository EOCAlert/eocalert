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
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
if [ "$#" -lt 2 ]; then
  echo "Usage: cloud/gcp/manage.sh stg|prd <command> [arguments], such as:" >&2
  echo "  cloud/gcp/manage.sh prd createsuperuser" >&2
  exit 1
fi
load_settings manage.sh "$1" PROJECT REGION DATABASE DATABASE_HOST DATABASE_USER \
  LANGUAGE_CODE TIME_ZONE
shift
check_tools docker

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
confirm

# The secrets, read into this script only: the same versions the live service
# uses, which deploy.sh fixed when it started it.
live_secrets="$(gcloud run services describe eocalert \
  --flatten='spec.template.spec.containers[0].env[]' \
  --format='csv[no-heading](spec.template.spec.containers[0].env.name,spec.template.spec.containers[0].env.valueFrom.secretKeyRef.key)' \
  "$r" "$p")"
live_version() { printf '%s\n' "$live_secrets" | awk -F, -v n="$1" '$1 == n { print $2 }'; }
key_version="$(live_version SECRET_KEY)"
password_version="$(live_version DATABASE_PASSWORD)"
if [ -z "$key_version" ] || [ -z "$password_version" ]; then
  echo "Couldn't read which secret versions the live service uses. It may not be" >&2
  echo "deployed yet (cloud/gcp/deploy.sh $environment), or gcloud's output has changed:" >&2
  echo "  gcloud run services describe eocalert $r $p" >&2
  exit 1
fi
if ! SECRET_KEY="$(gcloud secrets versions access "$key_version" --secret=secret-key "$p")" ||
  ! DATABASE_PASSWORD="$(gcloud secrets versions access "$password_version" \
    --secret=database-password "$p")"; then
  echo "Couldn't read the secrets: run cloud/gcp/setup.sh $environment first." >&2
  exit 1
fi
export SECRET_KEY DATABASE_PASSWORD

# Lets Docker download the live image, on a computer that has never deployed.
gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet >/dev/null 2>&1 || true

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
