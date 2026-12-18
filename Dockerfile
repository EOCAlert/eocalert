# syntax=docker/dockerfile:1

# EOCAlert's container image: the same image runs locally and on every cloud.

# Tailwind's standalone program, which generates the CSS (no Node). To update it,
# change the version in both URLs and both checksums (from the release's sha256sums.txt).
FROM scratch AS tailwind-amd64
ADD --chmod=755 --checksum=sha256:e47695cee3f0d90623a91f3939b08bdee610eb5ad99340adff9d4145b284d6cc \
    https://github.com/tailwindlabs/tailwindcss/releases/download/v4.3.5/tailwindcss-linux-x64 /tailwindcss
FROM scratch AS tailwind-arm64
ADD --chmod=755 --checksum=sha256:ffcd0d21dbd7c605dc12743ff0c0b47debc963c86b399674084c1c8f2c96ecad \
    https://github.com/tailwindlabs/tailwindcss/releases/download/v4.3.5/tailwindcss-linux-arm64 /tailwindcss
FROM tailwind-${TARGETARCH} AS tailwind

# Python: keep this FROM tag and .python-version identical; bump both together.
# Debian slim, not Alpine: Alpine's musl libc lacks ready-made wheels for some
# packages (sign-in and crypto libraries), which then need compiling.
FROM python:3.15.2-slim-trixie

LABEL org.opencontainers.image.licenses="Apache-2.0"

# uv, pinned (bump with the other tool versions).
COPY --from=ghcr.io/astral-sh/uv:0.13.13 /uv /bin/

# Install packages into the image's own Python (no virtual environment in a container).
ENV UV_PROJECT_ENVIRONMENT=/usr/local \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Dependencies first, so code changes don't reinstall them. --locked uses uv.lock
# exactly and fails if it's out of date with pyproject.toml.
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked --no-dev --no-install-project

# The code.
COPY . .

# The CSS for EOCAlert's own pages. Tailwind itself doesn't stay in the image.
RUN --mount=from=tailwind,source=/tailwindcss,target=/usr/local/bin/tailwindcss \
    tailwindcss --input styles/app.css --output static/css/app.css --minify

# Static files for WhiteNoise. Settings require these variables at startup;
# collectstatic doesn't touch the database, so build-only placeholders are enough.
RUN APP_ENV=prd \
    SECRET_KEY=build-only \
    ALLOWED_HOSTS=build \
    TRUSTED_PROXY_COUNT=0 \
    LANGUAGE_CODE=en-ca \
    TIME_ZONE=UTC \
    DATABASE_NAME=build \
    DATABASE_USER=build \
    DATABASE_PASSWORD=build \
    DATABASE_HOST=build \
    python manage.py collectstatic --noinput

# A new ID for each build, so open pages can tell that there's a newer EOCAlert
# (config/build_id.py). Docker reuses the last one when nothing has changed.
RUN python -c "import uuid; print(uuid.uuid4().hex)" > staticfiles/build_id.txt

# Run as a non-root user. It gets a home directory: gunicorn keeps a control
# socket there.
RUN useradd --uid 1000 --create-home app
USER app

# Cloud Run sets PORT (8080); locally scripts/run.sh sets 8000.
ENV PORT=8000
EXPOSE 8000

# exec: gunicorn becomes the main process and receives the platform's stop signal.
# One worker per vCPU, threads for concurrency (Cloud Run's guidance); raise
# GUNICORN_WORKERS on a larger container.
CMD ["sh", "-c", "exec gunicorn config.wsgi:application --bind 0.0.0.0:${PORT} --workers ${GUNICORN_WORKERS:-1} --threads ${GUNICORN_THREADS:-8} --access-logfile -"]
