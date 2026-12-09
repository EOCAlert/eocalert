#!/usr/bin/env bash
# Build the EOCAlert image.
#   scripts/build.sh               normal build
#   scripts/build.sh --no-cache    rebuild every layer
set -euo pipefail
cd "$(dirname "$0")/.."

(set -x; docker build -t eocalert "$@" .)
