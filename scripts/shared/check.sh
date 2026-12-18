#!/usr/bin/env bash
# Run every check: lint, format, the shell scripts, types, Django's own checks,
# and the tests.
#   scripts/shared/check.sh
# Runs on your computer with uv, using .env for settings. The tests need the
# local database (scripts/db.sh); they use their own, test_eocalert, never yours.
# Run it before pushing; to fix lint and formatting: uv run ruff check --fix . && uv run ruff format .
#
# ALSO RUN BY CI (.github/workflows/ci.yml): keep it working without .env and
# without calling Docker. In CI, the workflow provides the settings and database.
set -euo pipefail
cd "$(dirname "$0")/../.."

# Use .env when it exists (your computer); CI has none.
if [ -f .env ]; then export UV_ENV_FILE=.env; fi

(set -x; uv run ruff check .)
(set -x; uv run ruff format --check .)
# The shell scripts, following the files they load (-x).
(set -x; uv run shellcheck -x scripts/*.sh scripts/shared/*.sh cloud/gcp/*.sh)
(set -x; uv run ty check)
(set -x; uv run python manage.py check)
# Fails if a model changed without its migration. Writes nothing.
(set -x; uv run python manage.py makemigrations --check --dry-run)

# Creates test_eocalert, runs the migrations and tests in it, then deletes it.
# --noinput: replaces one left behind by an interrupted run.
if ! (set -x; uv run python manage.py test --noinput); then
  echo "Tests failed. If it says \"Connection refused\", start the database: scripts/db.sh" >&2
  exit 1
fi
echo "All checks passed."
