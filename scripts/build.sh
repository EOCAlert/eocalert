#!/usr/bin/env bash
# Build the EOCAlert image.
#   scripts/build.sh               normal build
#   scripts/build.sh --no-cache    rebuild every layer
# --pull fetches the latest base image under the same tag (Debian security fixes).
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

(set -x; docker build --pull -t eocalert "$@" .)
