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

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."

# Use .env when it exists (your computer); CI has none.
if [ -f .env ]; then export UV_ENV_FILE=.env; fi

# ruff check: Python mistakes and style. ruff format --check: only report what
# isn't formatted, without changing it. ".": this folder.
# ( ... ): a subshell, so the setting inside it ends with it.
#   set -x   show the command before running it
(set -x; uv run ruff check .)
(set -x; uv run ruff format --check .)
# Mistakes in the shell scripts, found by shellcheck. -x: follow the files they load.
(set -x; uv run shellcheck -x scripts/*.sh scripts/shared/*.sh cloud/gcp/*.sh)
# ty check: the Python types.
(set -x; uv run ty check)
# manage.py check: Django's own checks of the settings and models.
(set -x; uv run python manage.py check)
# manage.py makemigrations: fails if a model changed without its migration.
#   --check     fail instead of only reporting it
#   --dry-run   write nothing
(set -x; uv run python manage.py makemigrations --check --dry-run)

# manage.py test: creates test_eocalert, runs the migrations and tests in it,
# then deletes it.
#   --noinput   replace one left behind by an interrupted run, without asking
if ! (set -x; uv run python manage.py test --noinput); then
  echo "Tests failed. If it says \"Connection refused\", start the database: scripts/db.sh" >&2
  exit 1
fi
echo "All checks passed."
