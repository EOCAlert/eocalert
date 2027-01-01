# Shared by the scripts in this folder: reads an install's settings from Terraform,
# and shows each step. Not run on its own.
#
# Each cloud's folder has its own _common.sh, so it works without the others. Only
# load_settings differs: keep the rest the same in every copy (cloud/*/_common.sh and
# cloud/aws/*/_common.sh).
# shellcheck shell=bash
# shellcheck disable=SC2034  # the settings are used by the scripts

fail() {
  echo "$*" >&2
  exit 1
}

# Sets PROJECT_ID, REGION and the others in cloud/gcp/terraform/outputs.tf, and
# account to whoever is signed in.
#   load_settings <install>
load_settings() {
  local output name value
  PROJECT_ID="" REGION="" MODE="" ADDRESS="" DATABASE="" IMAGES="" BUILDS="" BUILDER="" RUNNER=""

  # terraform output: what the last apply gave back. (terraform.sh also warns about
  # a branch or uncommitted changes.)
  #   -raw settings   only the settings, as plain text
  output="$(cloud/terraform.sh "$1" output -raw settings)" ||
    fail "Couldn't read the install's settings. If its app isn't made yet, run: cloud/terraform.sh <install> apply"

  # Each NAME=value line becomes a variable.
  while IFS='=' read -r name value; do
    printf -v "$name" %s "$value"
  done <<<"$output"

  # Added to every gcloud command, so it never uses gcloud's default project.
  p="--project=$PROJECT_ID"
  r="--region=$REGION"

  # gcloud auth print-access-token: fails if the sign-in has expired. With no
  # keyboard (</dev/null) and --quiet, it can't stop to ask for the password.
  gcloud auth print-access-token --quiet </dev/null >/dev/null 2>&1 ||
    fail "Sign in first: gcloud auth login"
  account="$(gcloud config get account 2>/dev/null)"
}

confirm() {
  local answer=""
  printf 'Continue? (y/N) '
  read -r answer || true
  [ "$answer" = y ] || [ "$answer" = Y ] || fail "Stopped. Nothing was changed."
  echo
}

step() { printf '== %s\n' "$*"; }

# Shows a command, runs it, then a blank line. Secrets never go in a command line.
# (>&2: shown even when a script keeps what the command prints.)
run() {
  printf '$ %s\n' "$*" >&2
  local status=0
  "$@" || status=$?
  echo >&2
  return "$status"
}
