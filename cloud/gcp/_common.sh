# Shared by setup.sh, deploy.sh, manage.sh, stop.sh, start.sh and
# load_balancer.sh: reads and checks an environment's settings, and shows each
# step. Not run on its own.
# shellcheck shell=bash
# shellcheck disable=SC2034  # the settings and helpers are used by the scripts

# Reads cloud/gcp/<name>.env and checks it, before anything changes. The name is
# stg, prd, or ends in -stg or -prd, such as demo-prd, which sets the mode.
#   load_settings <script name> <name> <settings this script needs>
load_settings() {
  local script="$1" name other
  environment="$2"
  shift 2

  case "$environment" in
    stg | prd | *-stg | *-prd) ;;
    *) fail "Usage: cloud/gcp/$script <name>: stg, prd, or a name ending in -stg or -prd" ;;
  esac

  # stg or prd: the part after the last hyphen.
  mode="${environment##*-}"
  settings="cloud/gcp/$environment.env"
  [ -f "$settings" ] || fail "Copy cloud/gcp/.env.example to $settings, and fill it in."

  if grep -q $'\r' "$settings"; then
    fail "$settings has Windows line endings: save it with Unix (LF) ones."
  fi

  PROJECT_ID="" REGION="" DATABASE_SERVICE="" DATABASE_HOST="" DATABASE_USER=""
  DATABASE_TIER="" HOST="" DOMAIN_ROUTING="" MIN_INSTANCES="" MAX_INSTANCES=""

  # shellcheck source=/dev/null
  . "$settings"

  for name in "$@"; do
    [ -n "${!name}" ] || fail "Set $name in $settings."
  done

  # The values go into commands and Cloud Run's settings file, which these break.
  for name in PROJECT_ID REGION DATABASE_SERVICE DATABASE_HOST DATABASE_USER DATABASE_TIER HOST DOMAIN_ROUTING; do
    case "${!name}" in
      *'"'* | *\\* | *"'"* | *$'\n'*) fail "$name in $settings can't contain quotes, backslashes or line breaks." ;;
    esac
  done

  # Another settings file naming the same project: one is likely a copy.
  # (PROJECT_ID=value lines, as in .env.example, even with a comment after the value.)
  for other in cloud/gcp/*.env; do
    if [ "$other" != "$settings" ] && grep -qE "^PROJECT_ID=$PROJECT_ID([[:space:]]|$)" "$other"; then
      fail "$other also names $PROJECT_ID. If $settings is a copy of it, change its PROJECT_ID."
    fi
  done

  # The project is best named for EOCAlert and this install, such as
  # municipality-eocalert-prd. Named for another install: a copied or renamed file, so
  # stop. Any other name, such as the municipality's own: warn.
  project_warning=""
  case "$PROJECT_ID" in
    *eocalert-"$environment") ;;
    *eocalert-*stg | *eocalert-*prd) fail "$PROJECT_ID is named for another install. Check $settings." ;;
    *) project_warning="WARNING: THE PROJECT $PROJECT_ID DOESN'T END IN eocalert-$environment. CHECK THAT $settings NAMES THE RIGHT ONE." ;;
  esac

  # The choices, each one of the values listed in .env.example.
  case "$DATABASE_SERVICE" in
    neon) [ -n "$DATABASE_HOST" ] && [ -n "$DATABASE_USER" ] ||
      fail "With neon, set DATABASE_HOST and DATABASE_USER in $settings." ;;
    cloud_sql) [ -n "$DATABASE_TIER" ] || fail "With cloud_sql, set DATABASE_TIER in $settings." ;;
    *) fail "DATABASE_SERVICE in $settings must be neon or cloud_sql." ;;
  esac

  case "$DOMAIN_ROUTING" in
    # load_balancer: until load_balancer.sh has run, the app is reached at its run.app address.
    domain_mapping | load_balancer) ;;
    *) fail "DOMAIN_ROUTING in $settings must be domain_mapping or load_balancer." ;;
  esac

  for name in MIN_INSTANCES MAX_INSTANCES; do
    case "${!name}" in
      '' | *[!0-9]*) fail "$name in $settings must be a whole number, ex. 0 or 2." ;;
    esac
  done

  case "$DATABASE_HOST" in
    *-pooler*) fail "DATABASE_HOST in $settings must be Neon's direct address, without -pooler." ;;
  esac

  # An address only: a comma, * or leading dot would let other addresses through.
  case "$HOST" in
    *[!A-Za-z0-9.-]* | .* | *. | -* | *- | *..*)
      fail "HOST in $settings must be a name only, such as eocalert.yourmunicipality.ca."
      ;;
  esac

  # Added to every gcloud command, so it never uses gcloud's default project.
  p="--project=$PROJECT_ID"
  r="--region=$REGION"

  # Made by setup.sh, used by deploy.sh: the build storage, and the accounts
  # Cloud Run runs as and Cloud Build builds as.
  builds="$PROJECT_ID-builds"
  runner="eocalert-run@$PROJECT_ID.iam.gserviceaccount.com"
  builder="eocalert-build@$PROJECT_ID.iam.gserviceaccount.com"

  # This folder's git state, shown by confirm: a branch's scripts, or uncommitted
  # changes, would be used before they're merged. (Outside a git folder: no branch.)
  branch="$(git branch --show-current 2>/dev/null)" || true
  changes="$(git status --porcelain 2>/dev/null)" || true
}

# Checks the tools, and sets account to whoever is signed in.
check_tools() {
  command -v gcloud >/dev/null || fail "Install gcloud first: see the book, Chapter 27."
  account="$(gcloud config get account 2>/dev/null)"
  [ -n "$account" ] || fail "Sign in first: gcloud auth login"

  # gcloud auth print-access-token: fails if the sign-in has expired. With no
  # keyboard (</dev/null) and --quiet, it can't stop to ask for the password.
  gcloud auth print-access-token --quiet </dev/null >/dev/null 2>&1 ||
    fail "Your gcloud sign-in has expired: run gcloud auth login, then run this again."
}

# Asks before changing anything, after any warnings: the project's name, this
# folder's branch and uncommitted changes, and a load balancer still to make.
# A piped "y" answers it too, so a script can approve prd: pipe with care.
confirm() {
  local answer=""
  [ -z "$project_warning" ] || printf '%s\n\n' "$project_warning"
  [ "$branch" = main ] || printf 'WARNING: RUNNING FROM BRANCH %s, NOT MAIN.\n\n' "${branch:-(none)}"
  [ -z "$changes" ] || printf "WARNING: THIS FOLDER HAS UNCOMMITTED CHANGES. THEY'LL BE USED.\n\n"

  # With load_balancer, until load_balancer.sh has run (it makes the IP address).
  # gcloud compute addresses describe <address>: fails if it doesn't exist.
  #   --quiet     never ask, such as to turn on Compute Engine
  #   "$r" "$p"   the region and project
  if [ "$DOMAIN_ROUTING" = load_balancer ] && [ "$(basename "$0")" != load_balancer.sh ] &&
    ! gcloud compute addresses describe eocalert --quiet "$r" "$p" >/dev/null 2>&1; then
    printf 'WARNING: NO LOAD BALANCER YET. AFTER THE FIRST DEPLOY AND THE FIRST ADMIN, RUN cloud/gcp/load_balancer.sh %s.\n\n' "$environment"
  fi
  printf 'Continue? (y/N) '
  read -r answer || true
  [ "$answer" = y ] || [ "$answer" = Y ] || fail "Stopped. Nothing was changed. (When piping, send y first.)"
  echo
}

fail() {
  echo "$*" >&2
  exit 1
}

step() { printf '== %s\n' "$*"; }
done_step() { printf '%s\n\n' "$*"; }
already() { printf 'Already there.\n\n'; }

# Shows a command, runs it, then a blank line. Secrets never go in a command line.
run() {
  printf '$ %s\n' "$*"
  local status=0
  "$@" || status=$?
  echo
  return "$status"
}

# gcloud secrets create <name>: a new secret, with what's piped in as its value.
#   --data-file=-                       read the value from the pipe, never the command line
#   --replication-policy=user-managed   keep it only in the locations below
#   --locations                         the region
#   "$p"                                the project
store_secret() {
  run gcloud secrets create "$1" --data-file=- --replication-policy=user-managed \
    --locations="$REGION" "$p"
}
