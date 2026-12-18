#!/usr/bin/env bash
# Build the EOCAlert image.
#   scripts/build.sh               normal build
#   scripts/build.sh --no-cache    rebuild every layer
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

# docker build: build the image.
#   --pull        fetch the latest base image under the same tag (Debian security fixes)
#   -t eocalert   name it eocalert
#   "$@"          any extra options, such as --no-cache
#   .             build from this folder
(set -x; docker build --pull -t eocalert "$@" .)
