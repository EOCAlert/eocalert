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

# Sets PROFILE, REGION and the others in cloud/aws/fargate/terraform/outputs.tf, and
# account to whoever is signed in.
#   load_settings <install>
load_settings() {
  local output name value
  PROFILE="" REGION="" MODE="" ADDRESS="" RUNNING="" DESIRED_COUNT="" BUILDS="" SUBNETS="" SECURITY_GROUP=""

  # terraform output: what the last apply gave back. (terraform.sh also warns about
  # a branch or uncommitted changes.)
  #   -raw settings   only the settings, as plain text
  output="$(cloud/terraform.sh "$1" output -raw settings)" ||
    fail "Couldn't read the install's settings. If you're signed in, its app isn't made yet: run cloud/terraform.sh <install> apply"

  # Each NAME=value line becomes a variable.
  while IFS='=' read -r name value; do
    printf -v "$name" %s "$value"
  done <<<"$output"

  # Added to every aws command, so it never uses another account.
  p="--profile=$PROFILE"
  r="--region=$REGION"

  # Print long answers here, rather than opening them in a viewer.
  export AWS_PAGER=""

  # aws sts get-caller-identity: who is signed in. Fails if the sign-in has expired.
  #   --query Arn     only the account's number and the person
  #   --output text   without quotes
  account="$(aws sts get-caller-identity --query Arn --output text "$p" "$r")" ||
    fail "Sign in first: aws sso login --profile $PROFILE"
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
