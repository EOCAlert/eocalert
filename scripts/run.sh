#!/usr/bin/env bash
# Run the built image as it ships (gunicorn), with settings from .env.
# Open http://localhost:8000/admin/ — stop with Ctrl+C.
# The image holds the code from the last scripts/build.sh; rebuild after changes.
# Needs the local database: scripts/db.sh.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

if [ ! -f .env ]; then
  echo "No .env file: copy .env.example to .env and fill it in." >&2
  exit 1
fi

. scripts/_db_flags.sh
# Ctrl+C and closing the tab both stop it; Docker alone keeps it running when
# the tab closes.
trap 'docker stop eocalert >/dev/null 2>&1' INT HUP TERM
# docker run eocalert: the app, as it ships.
#   --rm                     delete the container when it stops
#   --name eocalert          the container's name, used by shell.sh
#   --env-file .env          the settings
#   $db_flags                the local database (scripts/_db_flags.sh), split on purpose
#   -p 127.0.0.1:8000:8000   reachable at localhost:8000, from this computer only
# ( ... ): a subshell, so the setting inside it ends with it.
#   set -x   show the command before running it
# shellcheck disable=SC2086
(set -x; docker run --rm --name eocalert --env-file .env $db_flags -p 127.0.0.1:8000:8000 eocalert) &
wait $! || true
