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
#
# Don't run it while a deploy is under way. It checks the live version again after
# you answer, but a short window remains while it downloads the image, in which a
# deploy could migrate the database ahead of the code this runs.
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

# The revision that's serving now, with its image (by fingerprint) and settings:
# the same database, language and secret versions as the live site, whatever
# this computer's settings file says. It's the revision that gets the traffic,
# which after a rollback isn't the newest one.
# Prints each revision that gets traffic, with its share: "name|percent".
read_traffic() {
  gcloud run services describe eocalert --flatten='status.traffic[]' \
    --format="value[separator='|'](status.traffic.revisionName,status.traffic.percent)" \
    "$r" "$p"
}
# The revision that gets all the traffic, if one does. A revision can be listed
# more than once, so its shares are added up.
full_revision() { awk -F'|' '{ s[$1] += $2 } END { for (k in s) if (s[k] == 100) print k }'; }

if ! traffic="$(read_traffic)" || [ -z "$traffic" ]; then
  echo "EOCAlert isn't deployed in $PROJECT yet: run cloud/gcp/deploy.sh $environment first." >&2
  exit 1
fi
revision="$(full_revision <<<"$traffic")"
if [ -z "$revision" ] || [ "$(wc -l <<<"$revision")" -ne 1 ]; then
  echo "No single revision gets all the traffic, so it isn't clear which one is live:" >&2
  echo "$traffic" >&2
  exit 1
fi
env_field='spec.containers[0].env'
if ! live="$(gcloud run revisions describe "$revision" --flatten="${env_field}[]" \
  --format="value[separator='|'](spec.containers[0].image,$env_field.name,$env_field.value,$env_field.valueFrom.secretKeyRef.key)" \
  "$r" "$p")"; then
  echo "Couldn't read revision $revision's settings. Try again; if it keeps failing:" >&2
  echo "  gcloud run revisions describe $revision $r $p" >&2
  exit 1
fi
image=""
settings_args=()
key_version=""
password_version=""
live_database=""
while IFS='|' read -r line_image name value version extra; do
  image="$line_image"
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
if [ -z "$image" ] || [ -z "$key_version" ] || [ -z "$password_version" ] ||
  [ -z "$live_database" ]; then
  echo "Couldn't read the live service's settings. It may not be deployed yet" >&2
  echo "(cloud/gcp/deploy.sh $environment), or gcloud's output has changed:" >&2
  echo "  gcloud run revisions describe $revision $r $p" >&2
  exit 1
fi

cat <<EOF
EOCAlert command for $PROJECT, as $account:

  python manage.py $*

It runs on this computer, with the code that's serving (revision $revision,
$image),
against the live $environment database ($live_database).

EOF
confirm

# A deploy may have finished while the question waited: the command must run on
# the revision that's serving now, or the old code would meet a newer database.
if ! traffic="$(read_traffic)"; then
  echo "Couldn't check the live version again, so nothing was run. Try again." >&2
  exit 1
fi
now="$(full_revision <<<"$traffic")"
if [ "$now" != "$revision" ]; then
  echo "The live version changed while waiting for the answer, so nothing was run." >&2
  echo "Run this again." >&2
  exit 1
fi

# Lets Docker download the live image, on a computer that has never deployed.
gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet >/dev/null 2>&1 || true

# The secrets, read into this script only: the versions the live service uses.
# Not exported: they're handed to docker run alone, below.
if ! secret_key="$(gcloud secrets versions access "$key_version" --secret=secret-key "$p")" ||
  ! database_password="$(gcloud secrets versions access "$password_version" \
    --secret=database-password "$p")"; then
  echo "Couldn't read the secrets: run cloud/gcp/setup.sh $environment first." >&2
  exit 1
fi

# A terminal for questions, but not when there's none.
tty_flag=""
if [ -t 0 ]; then tty_flag="-t"; fi

# Google's servers use linux/amd64, so on an Apple Mac Docker imitates it, which
# is slower but runs exactly the live image. The live settings are passed by
# value; the secrets only by name, from this script's environment.
printf '$ docker run … %s python manage.py %s\n\n' "$image" "$*"
# shellcheck disable=SC2086  # $tty_flag is empty or one flag
SECRET_KEY="$secret_key" DATABASE_PASSWORD="$database_password" \
  docker run --rm -i $tty_flag --platform linux/amd64 "${settings_args[@]}" \
  -e SECRET_KEY -e DATABASE_PASSWORD \
  "$image" python manage.py "$@"
