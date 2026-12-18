#!/usr/bin/env bash
# Run a Django management command in the container, with settings from .env.
#   scripts/manage.sh migrate
#   scripts/manage.sh createsuperuser
#   scripts/manage.sh makemigrations users
# The repo is mounted over /app, so commands see your current code (no rebuild
# needed) and files they create, such as migrations, land in your repo.
# Packages come from the image: after changing dependencies, run scripts/build.sh.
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

# A terminal for prompts (createsuperuser), but not when there's none (CI).
tty_flag=""
if [ -t 0 ]; then tty_flag="-t"; fi

. scripts/_db_flags.sh
# docker run eocalert python manage.py: the command, in a throwaway container.
#   --rm              delete the container afterwards
#   -i                pass on what's typed or piped
#   $tty_flag         -t when there's a terminal, for prompts
#   --env-file .env   the settings
#   $db_flags         the local database (scripts/_db_flags.sh), split on purpose
#   -v "$PWD":/app    this folder over /app, so it uses your current code
#   "$@"              the Django command, such as migrate
# ( ... ): a subshell, so the setting inside it ends with it.
#   set -x   show the command before running it
# shellcheck disable=SC2086
(set -x; docker run --rm -i $tty_flag --env-file .env $db_flags -v "$PWD":/app eocalert python manage.py "$@")
