# Shared by setup.sh, deploy.sh and manage.sh: reading and checking an
# environment's settings, and the way each script shows its work. Not run on its
# own: each script loads it with ". cloud/gcp/_common.sh".
# shellcheck shell=bash
# shellcheck disable=SC2034  # settings and helpers are used by the scripts

export DOCKER_CLI_HINTS=false

# Reads cloud/gcp/<environment>.env and checks every value, before anything changes.
#   load_settings <script name> <environment> <the settings this script needs>
# Sets environment, settings, PROJECT, REGION, DATABASE, DATABASE_HOST,
# DATABASE_USER, LANGUAGE_CODE, TIME_ZONE and HOST, and p and r for the commands.
load_settings() {
  local script="$1" name
  environment="$2"
  shift 2
  case "$environment" in
    stg | prd) ;;
    *)
      echo "Usage: cloud/gcp/$script stg|prd, with cloud/gcp/<environment>.env filled in." >&2
      exit 1
      ;;
  esac
  settings="cloud/gcp/$environment.env"
  if [ ! -f "$settings" ]; then
    echo "Copy cloud/gcp/$environment.env.example to $settings, and fill it in." >&2
    exit 1
  fi
  if grep -q $'\r' "$settings"; then
    echo "$settings has Windows line endings: save it with Unix (LF) line endings." >&2
    exit 1
  fi
  # Used by the scripts that load this file.
  # shellcheck disable=SC2034
  PROJECT=""
  REGION=""
  DATABASE=""
  DATABASE_HOST=""
  DATABASE_USER=""
  LANGUAGE_CODE=""
  TIME_ZONE=""
  HOST=""
  HSTS_SECONDS=""
  # shellcheck source=/dev/null
  . "$settings"

  for name in "$@"; do
    if [ -z "${!name}" ]; then
      echo "Set $name in $settings (see $environment.env.example)." >&2
      exit 1
    fi
  done
  # These values end up in commands and in Cloud Run's settings file, where any
  # of these characters would break them or slip in an extra setting.
  for name in PROJECT REGION DATABASE DATABASE_HOST DATABASE_USER LANGUAGE_CODE TIME_ZONE HOST; do
    case "${!name}" in
      *'"'* | *\\* | *"'"* | *$'\n'* | *$'\r'*)
        echo "$name in $settings can't contain quotes, backslashes or line breaks." >&2
        exit 1
        ;;
    esac
  done
  # The project must be named for EOCAlert and for this environment, so a copied
  # settings file can't send staging to production.
  case "$PROJECT" in
    *eocalert*-"$environment") ;;
    *)
      echo "$PROJECT doesn't look like EOCAlert's $environment project: its ID must" >&2
      echo "contain \"eocalert\" and end in -$environment. Check $settings." >&2
      exit 1
      ;;
  esac
  if [ "$DATABASE" != neon ]; then
    echo "DATABASE=$DATABASE in $settings isn't supported yet: only neon. Cloud SQL comes later." >&2
    exit 1
  fi
  case "$DATABASE_HOST" in
    *-pooler*)
      echo "DATABASE_HOST in $settings is Neon's pooled address: use the direct one, without -pooler." >&2
      exit 1
      ;;
  esac
  case "$HSTS_SECONDS" in
    *[!0-9]*)
      echo "HSTS_SECONDS in $settings must be a number of seconds, such as 3600." >&2
      exit 1
      ;;
  esac
  # Only the letters, digits, dots and hyphens of an address: anything else, such
  # as a comma or *, could let other addresses through Django's checks. A leading
  # dot would let in every address under the domain.
  case "$HOST" in
    *[!A-Za-z0-9.-]* | .* | *. | -* | *- | *..*)
      echo "HOST in $settings must be a name only, such as eocalert.yourmunicipality.ca," >&2
      echo "without https:// or a slash." >&2
      exit 1
      ;;
  esac

  # Every command names its project and region: never gcloud's default project.
  p="--project=$PROJECT"
  r="--region=$REGION"
}

# Checks the tools, and sets account to whoever is signed in to gcloud.
#   check_tools          gcloud only
#   check_tools docker   gcloud and a running Docker
check_tools() {
  if ! command -v gcloud >/dev/null; then
    echo "Install gcloud first: see the book, Chapter 27." >&2
    exit 1
  fi
  if [ "${1:-}" = docker ]; then
    if ! command -v docker >/dev/null || ! docker info >/dev/null 2>&1; then
      echo "Docker isn't running: start Docker Desktop, then run this again." >&2
      exit 1
    fi
  fi
  account="$(gcloud config get account 2>/dev/null)"
  if [ -z "$account" ]; then
    echo "Sign in first: gcloud auth login" >&2
    exit 1
  fi
}

# Asks before changing anything, on the terminal itself: never from piped input,
# which belongs to the command (such as "manage.sh prd shell < fix.py").
confirm() {
  local answer=""
  printf 'Continue? (y/N) '
  if ! read -r answer 2>/dev/null </dev/tty; then
    echo
    echo "This asks before changing anything, so run it in a terminal." >&2
    exit 1
  fi
  if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
    echo "Stopped. Nothing was changed."
    exit 1
  fi
  echo
}

# A heading before each part, and a blank line after it, so the output is easy to follow.
step() { printf '== %s\n' "$*"; }
done_step() { printf '%s\n\n' "$*"; }
# For a part that exists already: the same blank line as after a command.
already() { printf 'Already there.\n\n'; }
# Shows a command, runs it, then leaves a blank line. Secrets never appear in a
# command line.
run() {
  printf '$ %s\n' "$*"
  local status=0
  "$@" || status=$?
  echo
  return "$status"
}
