#!/usr/bin/env bash
# Run a Django management command in the container, with settings from .env.
#   scripts/manage.sh migrate
#   scripts/manage.sh createsuperuser
#   scripts/manage.sh makemigrations users
# The repo is mounted over /app, so commands see your current code (no rebuild
# needed) and files they create, such as migrations, land in your repo.
# Packages come from the image: after changing dependencies, run scripts/build.sh.
# Needs the local database: scripts/db.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

if [ ! -f .env ]; then
  echo "No .env file: copy .env.example to .env and fill it in." >&2
  exit 1
fi

# A terminal for prompts (createsuperuser), but not when there's none (CI).
tty_flag=""
if [ -t 0 ]; then tty_flag="-t"; fi

. scripts/_db_flags.sh
# $db_flags holds several flags: split on purpose.
# shellcheck disable=SC2086
(set -x; docker run --rm -i $tty_flag --env-file .env $db_flags -v "$PWD":/app eocalert python manage.py "$@")
