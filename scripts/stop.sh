#!/usr/bin/env bash
# Stop the container started by scripts/run.sh.
set -euo pipefail

(set -x; docker stop eocalert)
