#!/usr/bin/env bash
# Stop the container started by scripts/run.sh.
set -euo pipefail
export DOCKER_CLI_HINTS=false

if [ -z "$(docker ps --quiet --filter name=^eocalert$)" ]; then
  echo "Nothing to stop."
  exit 0
fi

(set -x; docker stop eocalert)
