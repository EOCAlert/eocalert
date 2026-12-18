#!/usr/bin/env bash
# The local development database: Postgres in its own container.
#   scripts/db.sh          start it in this terminal; Ctrl+C stops it (the data stays)
#   scripts/db.sh psql     open a psql prompt
#   scripts/db.sh reset    delete all its data and start fresh
# The data lives in the Docker volume eocalert-db, not in the container.
# The name, user, password, and port come from .env. The first start creates the
# user and password; to change them later, use reset.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

# Match production's Postgres version, and change .github/workflows/ci.yml with it.
image="postgres:18.7-trixie"

if ! grep -q '^DATABASE_HOST=localhost$' .env 2>/dev/null; then
  echo "Set DATABASE_HOST=localhost in .env (see .env.example)." >&2
  exit 1
fi

env_value() { sed -n "s/^$1=//p" .env | tail -n 1; }
db_name="$(env_value DATABASE_NAME)"
db_user="$(env_value DATABASE_USER)"
db_port="$(env_value DATABASE_PORT)"
db_port="${db_port:-5432}"
# Passed to Docker by name, so the printed command doesn't show it.
POSTGRES_PASSWORD="$(env_value DATABASE_PASSWORD)"
export POSTGRES_PASSWORD

running() { [ -n "$(docker ps --quiet --filter name=^eocalert-db$)" ]; }

start() {
  if running; then
    echo "Already running on localhost:$db_port"
    return
  fi
  # The app's container reaches the database over this private network.
  # docker network inspect / create eocalert: create the network if it's missing.
  docker network inspect eocalert >/dev/null 2>&1 || docker network create eocalert >/dev/null
  echo "Starting on localhost:$db_port. Ctrl+C stops it; the data stays."
  # Ctrl+C and closing the tab both stop it; Docker alone keeps it running when
  # the tab closes.
  trap 'docker stop eocalert-db >/dev/null 2>&1' INT HUP TERM
  # docker run postgres: the database, in a container.
  #   --rm                                 delete the container when it stops (the data stays)
  #   --name eocalert-db                   the container's name
  #   --network eocalert                   the network the app's container uses
  #   -e POSTGRES_DB                       the database to create
  #   -e POSTGRES_USER                     its user
  #   -e POSTGRES_PASSWORD                 its password, by name only, so it never shows
  #   -p "127.0.0.1:$db_port:5432"         its port, reachable from this computer only
  #   -v eocalert-db:/var/lib/postgresql   keep the data in the volume eocalert-db
  #   "$image"                             the Postgres version
  # ( ... ): a subshell, so the setting inside it ends with it.
  #   set -x   show the command before running it
  (set -x; docker run --rm --name eocalert-db --network eocalert \
    -e POSTGRES_DB="$db_name" -e POSTGRES_USER="$db_user" -e POSTGRES_PASSWORD \
    -p "127.0.0.1:$db_port:5432" -v eocalert-db:/var/lib/postgresql "$image") &
  wait $! || true
}

case "${1:-}" in
  "") start ;;
  # docker exec eocalert-db psql: a psql prompt in the running database.
  #   -it   a terminal, for typing
  #   -U    the user
  #   -d    the database
  psql) docker exec -it eocalert-db psql -U "$db_user" -d "$db_name" ;;
  reset)
    read -r -p "Delete ALL data in the local database? [y/N] " answer || true
    if [ "$answer" != "y" ]; then exit 1; fi
    if running; then (set -x; docker stop eocalert-db); fi
    # docker volume rm: delete the data. --force: no error if it's already gone.
    (set -x; docker volume rm --force eocalert-db)
    start
    ;;
  *)
    echo "Usage: scripts/db.sh [psql|reset]" >&2
    exit 1
    ;;
esac
