#!/usr/bin/env bash
# A bash shell inside the container: the running one if scripts/run.sh is up,
# otherwise a throwaway container from the image (the code as built).
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

if [ -n "$(docker ps --quiet --filter name=^eocalert$)" ]; then
  # docker exec eocalert bash: a shell in the running app. -it: a terminal, for typing.
  (set -x; docker exec -it eocalert bash)
else
  if [ ! -f .env ]; then
    echo "No .env file: copy .env.example to .env and fill it in." >&2
    exit 1
  fi
  . scripts/_db_flags.sh
  # docker run eocalert bash: a shell in a throwaway container.
  #   --rm              delete the container afterwards
  #   -it               a terminal, for typing
  #   --env-file .env   the settings
  #   $db_flags         the local database (scripts/_db_flags.sh), split on purpose
  # shellcheck disable=SC2086
  (set -x; docker run --rm -it --env-file .env $db_flags eocalert bash)
fi
