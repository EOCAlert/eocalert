#!/usr/bin/env bash
# Run the built image as it ships (gunicorn), with settings from .env.
# Open http://localhost:8000/admin/ — stop with Ctrl+C or scripts/stop.sh.
# The image holds the code from the last scripts/build.sh; rebuild after changes.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
  echo "No .env file: copy .env.example to .env and fill it in." >&2
  exit 1
fi

(set -x; docker run --rm --name eocalert --env-file .env -e PORT=8000 -p 8000:8000 eocalert)
