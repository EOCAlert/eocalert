#!/usr/bin/env bash
# Run a Django management command against one environment's database on Google
# Cloud, from this computer, with the live service's code and settings.
#   cloud/gcp/manage.sh prd createsuperuser
#   cloud/gcp/manage.sh stg showmigrations
#   cloud/gcp/manage.sh prd shell -c "$(cat fix.py)"
#   cloud/gcp/manage.sh demo-prd createsuperuser  another install
# Reads the project and region from cloud/gcp/<name>.env, and the rest
# from the live service. Needs gcloud, signed in, and Docker running.
#
# The secrets are passed to Docker by name only, so they never appear on screen.
# It uses the newest deployed version: after a rollback, deploy again first.
# Don't run it during a deploy: the code and the database could briefly differ.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
[ "$#" -ge 2 ] || fail "Usage: cloud/gcp/manage.sh <name> <command>, such as: cloud/gcp/manage.sh demo-prd createsuperuser"
load_settings manage.sh "$1" PROJECT_ID REGION DATABASE_SERVICE
shift
check_tools docker

# gcloud run services describe eocalert: the live service's image and settings, one
# per line: image|name|value|secret version.
#   --flatten   one line per setting
#   --format    which fields to print, separated by |
#   "$r" "$p"   the region and project
container='spec.template.spec.containers[0]'
live="$(gcloud run services describe eocalert --flatten="$container.env[]" \
  --format="value[separator='|']($container.image,$container.env.name,$container.env.value,$container.env.valueFrom.secretKeyRef.key)" \
  "$r" "$p")" || fail "EOCAlert isn't deployed in $PROJECT_ID yet: run cloud/gcp/deploy.sh first."
settings_args=()
image="" key_version="" password_version="" database=""
while IFS='|' read -r line_image name value version; do
  image="$line_image"
  case "$name" in
    SECRET_KEY) key_version="$version" ;;
    DATABASE_PASSWORD) password_version="$version" ;;
    *) settings_args+=(-e "$name=$value") ;;
  esac
  [ "$name" != DATABASE_HOST ] || database="$value"
done <<<"$live"
[ -n "$image" ] && [ -n "$key_version" ] && [ -n "$password_version" ] ||
  fail "Couldn't read the live service's settings."

cat <<EOF
EOCAlert command for $PROJECT_ID, as $account:

  python manage.py $*

It runs on this computer, with the live code ($image),
against the live $environment database ($database).

EOF
confirm

# gcloud auth configure-docker <registry>: let Docker download with your gcloud sign-in.
#   --quiet   don't ask to confirm
run gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet
# gcloud secrets versions access <version>: print a secret's value. Read into this
# script only, and handed to docker run alone.
#   --secret   which secret
#   "$p"       the project
secret_key="$(gcloud secrets versions access "$key_version" --secret=secret-key "$p")"
database_password="$(gcloud secrets versions access "$password_version" --secret=database-password "$p")"
tty_flag=""
[ ! -t 0 ] || tty_flag="-t"

printf '$ docker run … %s python manage.py %s\n\n' "$image" "$*"
# docker run <image> python manage.py: the command, in a throwaway container.
#   --rm                       delete the container afterwards
#   -i                         pass on what's typed or piped
#   $tty_flag                  -t when there's a terminal, for prompts such as createsuperuser
#   --platform linux/amd64     Google's servers' kind: a Mac imitates it, so it's slower, but exact
#   "${settings_args[@]}"      the live settings, each as -e NAME=value
#   -e SECRET_KEY              the secrets, by name only, so they never show
#   -e DATABASE_PASSWORD       (the same)
# shellcheck disable=SC2086  # $tty_flag is empty or one flag
SECRET_KEY="$secret_key" DATABASE_PASSWORD="$database_password" \
  docker run --rm -i $tty_flag --platform linux/amd64 "${settings_args[@]}" \
  -e SECRET_KEY -e DATABASE_PASSWORD "$image" python manage.py "$@"
