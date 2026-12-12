# EOCAlert

[![ci](https://github.com/EOCAlert/eocalert/actions/workflows/ci.yml/badge.svg)](https://github.com/EOCAlert/eocalert/actions/workflows/ci.yml)

## Scripts

Everything in `scripts/` runs on your own computer. Scripts in `scripts/shared/` also run in CI
(GitHub Actions), so they must work without `.env` and without calling Docker.

| Script | What it does | Runs |
|---|---|---|
| `shared/check.sh` | Lint, format, types, Django's checks, and the tests — run it before pushing, with `db.sh` running | Locally and in CI |
| `db.sh` | Runs the local Postgres database in a terminal tab; also `psql` and `reset` | Locally |
| `build.sh` | Builds the Docker image | Locally |
| `run.sh` | Runs the app in Docker, in a terminal tab | Locally |
| `manage.sh` | Runs a Django management command in the container | Locally |
| `shell.sh` | Opens a shell in the container | Locally |
| `list_updates.sh` | Lists available package, uv, and GitHub Actions updates | Locally |
