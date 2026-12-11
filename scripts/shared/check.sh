#!/usr/bin/env bash
# Run every check: lint, format, types, and Django's own checks.
#   scripts/shared/check.sh
# Runs on your computer with uv (no Docker needed), using .env for settings.
# Run it before pushing; to fix lint and formatting: uv run ruff check --fix . && uv run ruff format .
#
# ALSO RUN BY CI (.github/workflows/ci.yml): keep it working without .env
# and without Docker. In CI, the settings come from the workflow instead.
set -euo pipefail
cd "$(dirname "$0")/../.."

# Use .env when it exists (your computer); CI has none.
if [ -f .env ]; then export UV_ENV_FILE=.env; fi

(set -x; uv run ruff check .)
(set -x; uv run ruff format --check .)
(set -x; uv run ty check)
(set -x; uv run python manage.py check)
# Fails if a model changed without its migration. Writes nothing.
(set -x; uv run python manage.py makemigrations --check --dry-run)

echo "All checks passed."
