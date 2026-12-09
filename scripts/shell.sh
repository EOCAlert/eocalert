#!/usr/bin/env bash
# A bash shell inside the container: the running one if scripts/run.sh is up,
# otherwise a throwaway container from the image.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -n "$(docker ps --quiet --filter name=^eocalert$)" ]; then
  (set -x; docker exec -it eocalert bash)
else
  (set -x; docker run --rm -it --env-file .env eocalert bash)
fi
