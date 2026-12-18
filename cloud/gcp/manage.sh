#!/usr/bin/env bash
# Run a Django management command against one environment's database on Google
# Cloud, from this computer, with the code that's live there.
#   cloud/gcp/manage.sh prd createsuperuser
#   cloud/gcp/manage.sh stg showmigrations
# Reads the project and region from cloud/gcp/<environment>.env, and everything
# else from the live service. Needs gcloud, signed in, and Docker running.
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
load_settings manage.sh "$1" PROJECT REGION DATABASE
shift
check_tools docker

# The image that's live now, by its fingerprint, and its settings: the same
# database, language and secret versions as the live site, whatever this
# computer's settings file says.
if ! image="$(gcloud run services describe eocalert \
  --format='value(spec.template.spec.containers[0].image)' "$r" "$p")" || [ -z "$image" ]; then
  echo "EOCAlert isn't deployed in $PROJECT yet: run cloud/gcp/deploy.sh $environment first." >&2
  exit 1
fi
env_field='spec.template.spec.containers[0].env'
live="$(gcloud run services describe eocalert --flatten="${env_field}[]" \
  --format="value[separator='|']($env_field.name,$env_field.value,$env_field.valueFrom.secretKeyRef.key)" \
  "$r" "$p")"
settings_args=()
key_version=""
password_version=""
live_database=""
while IFS='|' read -r name value version extra; do
  # A | inside a value would shift the parts: stop rather than misread it.
  if [ -n "$extra" ]; then
    echo "A live setting, $name, contains |, so it can't be read safely." >&2
    exit 1
  fi
  case "$name" in
    SECRET_KEY) key_version="$version" ;;
    DATABASE_PASSWORD) password_version="$version" ;;
    "") ;;
    *)
      settings_args+=(-e "$name=$value")
      if [ "$name" = DATABASE_HOST ]; then live_database="$value"; fi
      ;;
  esac
done <<<"$live"
if [ -z "$key_version" ] || [ -z "$password_version" ] || [ -z "$live_database" ]; then
  echo "Couldn't read the live service's settings. It may not be deployed yet" >&2
  echo "(cloud/gcp/deploy.sh $environment), or gcloud's output has changed:" >&2
  echo "  gcloud run services describe eocalert $r $p" >&2
  exit 1
fi

cat <<EOF
EOCAlert command for $PROJECT, as $account:

  python manage.py $*

It runs on this computer, with the code that's live ($image),
against the live $environment database ($live_database).

EOF
confirm

# The secrets, read into this script only: the versions the live service uses.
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
# is slower but runs exactly the live image. The live settings are passed by
# value; the secrets only by name, from this script's environment.
printf '$ docker run … %s python manage.py %s\n\n' "$image" "$*"
# shellcheck disable=SC2086  # $tty_flag is empty or one flag
docker run --rm -i $tty_flag --platform linux/amd64 "${settings_args[@]}" \
  -e SECRET_KEY -e DATABASE_PASSWORD \
  "$image" python manage.py "$@"
