#!/usr/bin/env bash
# Set up one environment on Google Cloud: everything EOCAlert needs before its
# first deploy. Safe to run again: it skips what already exists, and finishes
# what an interrupted run left undone.
#   cloud/gcp/setup.sh stg
#   cloud/gcp/setup.sh prd
# Reads cloud/gcp/<environment>.env (copy <environment>.env.example first).
# The project's ID must contain "eocalert" and end in -stg or -prd, matching.
# Needs gcloud, signed in (gcloud auth login), and the eocalert image built
# (scripts/build.sh), which makes the secret key.
#
# Done by hand first, once (see the book, Chapter 27): the Google Cloud account
# with 2-Step Verification, the billing account and budget alert, the project,
# and linking the project to billing. With Neon, also the Neon project.
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings setup.sh "${1:-}" PROJECT REGION DATABASE
check_tools

cat <<EOF
EOCAlert setup for $PROJECT, in $REGION, as $account

It will:
  1. turn on Cloud Run, Artifact Registry, Secret Manager, Cloud Build and IAM
  2. create image storage named eocalert, keeping only the 10 newest images
  3. create the secrets secret-key and database-password ($DATABASE)
  4. create the account eocalert-run, which can read only those two secrets

It skips what already exists. The only thing it deletes is images older than
the 10 newest, which Google removes by itself from then on.

EOF
confirm

step "Checking the billing for $PROJECT"
if ! billing="$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)')"; then
  echo "Couldn't read $PROJECT's billing: check the project ID in $settings, and that" >&2
  echo "$account can open the project in the Google Cloud console." >&2
  exit 1
fi
if [ "$billing" != "True" ]; then
  echo "$PROJECT isn't linked to a billing account. Link it in the Google Cloud console" >&2
  echo "(Billing, then Link a billing account), then run this again." >&2
  exit 1
fi
done_step "Billing is linked."

step "Turning on Cloud Run, Artifact Registry, Secret Manager, Cloud Build and IAM"
services="run.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com"
services="$services cloudbuild.googleapis.com iam.googleapis.com"
printf '$ gcloud services enable %s %s\n' "$services" "$p"
# Google answers with a long operation ID: shown only if something goes wrong.
# shellcheck disable=SC2086
if ! output="$(gcloud services enable $services "$p" 2>&1)"; then
  echo "$output" >&2
  exit 1
fi
echo
done_step "On."

step "Image storage: the eocalert repository in $REGION"
if gcloud artifacts repositories describe eocalert --location="$REGION" "$p" >/dev/null 2>&1; then
  already
else
  run gcloud artifacts repositories create eocalert --repository-format=docker \
    --location="$REGION" --description="EOCAlert container images" "$p"
fi
# Keep the 10 newest images, so going back to an earlier version still works, and
# delete the rest, to stay within the free storage.
run gcloud artifacts repositories set-cleanup-policies eocalert --location="$REGION" \
  --policy=cloud/gcp/cleanup-policy.json --no-dry-run --format=none "$p"
done_step "Keeps the 10 newest images."

# none: no such secret. empty: the secret exists with no value at all, as an
# interrupted run can leave it. disabled: it has values, but someone has turned
# them all off or destroyed them. ready: it has a value in use. If Google can't
# be asked, this fails, and the script stops: it never guesses, so it can't
# replace a secret that's in use.
secret_state() {
  local found all enabled
  found="$(gcloud secrets list --format='value(name.basename())' "$p")" || return 1
  if ! printf '%s\n' "$found" | grep -qx "$1"; then
    echo none
    return
  fi
  all="$(gcloud secrets versions list "$1" --limit=1 --format='value(name)' "$p")" || return 1
  enabled="$(gcloud secrets versions list "$1" --filter=state:ENABLED --limit=1 \
    --format='value(name)' "$p")" || return 1
  if [ -n "$enabled" ]; then
    echo ready
  elif [ -n "$all" ]; then
    echo disabled
  else
    echo empty
  fi
}
check_secret() {
  if ! state="$(secret_state "$1")"; then
    echo "Couldn't check $1 in $PROJECT, so nothing was changed. Try again." >&2
    exit 1
  fi
  if [ "$state" = disabled ]; then
    echo "Every version of $1 in $PROJECT is disabled or destroyed, perhaps on purpose." >&2
    echo "This script won't replace it: in Secret Manager, enable a disabled version, or" >&2
    echo "add a new one." >&2
    exit 1
  fi
}
# Stores what's piped in as the secret's value, creating the secret if needed.
store_secret() {
  if [ "$2" = none ]; then
    run gcloud secrets create "$1" --data-file=- --replication-policy=user-managed \
      --locations="$REGION" "$p"
  else
    run gcloud secrets versions add "$1" --data-file=- "$p"
  fi
}

step "Secret: secret-key, Django's signing key"
check_secret secret-key
if [ "$state" = ready ]; then
  echo "Already there. To replace it, add a new version (everyone is signed out once)."
  echo
else
  if ! command -v docker >/dev/null; then
    echo "Install Docker first: it makes the secret key with the eocalert image." >&2
    exit 1
  fi
  if ! docker info >/dev/null 2>&1; then
    echo "Docker isn't running: start Docker Desktop, then run this again." >&2
    exit 1
  fi
  if ! docker image inspect eocalert >/dev/null 2>&1; then
    echo "Build the image first: scripts/build.sh" >&2
    exit 1
  fi
  # No network: the key is made entirely inside the container.
  if ! key="$(docker run --rm --network=none eocalert python -c \
    "from django.core.management.utils import get_random_secret_key as k; print(k(), end='')")"; then
    key=""
  fi
  # Django's keys are 50 characters: anything shorter means something went wrong.
  if [ "${#key}" -lt 50 ]; then
    echo "Couldn't make the secret key with the eocalert image. Nothing was stored." >&2
    exit 1
  fi
  printf %s "$key" | store_secret secret-key "$state"
  unset key
  done_step "Stored."
fi

step "Secret: database-password ($DATABASE)"
check_secret database-password
if [ "$state" = ready ]; then
  already
else
  # Neon, checked at the start.
  echo "In Neon: Connect, choose the $environment branch, the eocalert database and the"
  echo "neondb_owner role, then Show password, and copy only the password."
  # Without IFS=, read drops spaces copied before or after it: Neon passwords have none.
  read -rs -p "Paste the password (it won't show), then press Return: " password
  echo
  if [ -z "$password" ]; then
    echo "No password given. Nothing was stored." >&2
    exit 1
  fi
  printf %s "$password" | store_secret database-password "$state"
  unset password
  done_step "Stored."
fi

step "The account Cloud Run runs as: eocalert-run"
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
if gcloud iam service-accounts describe "$runner" "$p" >/dev/null 2>&1; then
  already
else
  run gcloud iam service-accounts create eocalert-run --display-name="EOCAlert on Cloud Run" "$p"
fi
# It may read these two secrets, and nothing else. A brand-new account can take a
# minute to be usable, so each permission is tried a few times.
for secret in secret-key database-password; do
  for attempt in 1 2 3 4 5 6; do
    if run gcloud secrets add-iam-policy-binding "$secret" \
      --member="serviceAccount:$runner" --role=roles/secretmanager.secretAccessor \
      --format=none "$p"; then
      break
    fi
    if [ "$attempt" = 6 ]; then
      echo "Couldn't give eocalert-run access to $secret. Run this script again in a minute." >&2
      exit 1
    fi
    echo "Not ready yet: trying again in 10 seconds."
    sleep 10
  done
done
done_step "It can read secret-key and database-password."

echo "Done: $PROJECT is ready for its first deploy."
echo
echo "Next: cloud/gcp/deploy.sh $environment"
