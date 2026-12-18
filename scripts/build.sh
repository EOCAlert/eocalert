#!/usr/bin/env bash
# Build the EOCAlert image.
#   scripts/build.sh               normal build
#   scripts/build.sh --no-cache    rebuild every layer

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/.."
export DOCKER_CLI_HINTS=false

# docker build: build the image.
#   --pull        fetch the latest base image under the same tag (Debian security fixes)
#   -t eocalert   name it eocalert
#   "$@"          any extra options, such as --no-cache
#   .             build from this folder
# ( ... ): a subshell, so the setting inside it ends with it.
#   set -x   show the command before running it
(set -x; docker build --pull -t eocalert "$@" .)
