#!/usr/bin/env bash
# Set up one environment on Google Cloud, once. Safe to run again: it skips what
# already exists.
#   cloud/gcp/setup.sh stg
#   cloud/gcp/setup.sh prd
# Reads cloud/gcp/<environment>.env. Needs gcloud, signed in, and the eocalert
# image built (scripts/build.sh), which makes the secret key.
#
# Done by hand first (the book, Chapter 27): the account with 2-Step
# Verification, the billing account and budget alert, the project and its
# billing link, and with Neon, the Neon project.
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
the 10 newest.

EOF
confirm

step "Checking the billing"
billing="$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)')" ||
  fail "Couldn't read $PROJECT: check the project ID in $settings."
[ "$billing" = True ] || fail "Link $PROJECT to a billing account in the console, then run this again."
done_step "Linked."

step "Turning on the services"
run gcloud services enable run.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com cloudbuild.googleapis.com iam.googleapis.com "$p"

step "Image storage: eocalert, in $REGION"
if gcloud artifacts repositories describe eocalert --location="$REGION" "$p" >/dev/null 2>&1; then
  already
else
  run gcloud artifacts repositories create eocalert --repository-format=docker \
    --location="$REGION" "$p"
fi
# The 10 newest images, so going back still works, within the free storage.
run gcloud artifacts repositories set-cleanup-policies eocalert --location="$REGION" \
  --policy=cloud/gcp/cleanup-policy.json --no-dry-run --format=none "$p"

# Stores what's piped in as a new secret.
store_secret() {
  run gcloud secrets create "$1" --data-file=- --replication-policy=user-managed \
    --locations="$REGION" "$p"
}
has_secret() { gcloud secrets describe "$1" "$p" >/dev/null 2>&1; }

step "Secret: secret-key, Django's signing key"
if has_secret secret-key; then
  already
else
  docker image inspect eocalert >/dev/null 2>&1 || fail "Start Docker and build the image first: scripts/build.sh"
  key="$(docker run --rm --network=none eocalert python -c \
    "from django.core.management.utils import get_random_secret_key as k; print(k(), end='')")"
  [ "${#key}" -ge 50 ] || fail "Couldn't make the secret key. Nothing was stored."
  printf %s "$key" | store_secret secret-key
  unset key
fi

step "Secret: database-password"
if has_secret database-password; then
  already
else
  echo "In Neon: Connect, the $environment branch, the eocalert database, Show password."
  read -rs -p "Paste only the password (it won't show), then press Return: " password
  echo
  [ -n "$password" ] || fail "No password given. Nothing was stored."
  printf %s "$password" | store_secret database-password
  unset password
fi

step "The account Cloud Run runs as: eocalert-run"
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
if gcloud iam service-accounts describe "$runner" "$p" >/dev/null 2>&1; then
  already
else
  run gcloud iam service-accounts create eocalert-run "$p"
fi
# It may read the two secrets, and nothing else. A new account can take a minute
# to be usable, so this is tried a few times.
for secret in secret-key database-password; do
  for attempt in 1 2 3 4 5 6; do
    run gcloud secrets add-iam-policy-binding "$secret" --member="serviceAccount:$runner" \
      --role=roles/secretmanager.secretAccessor --format=none "$p" && break
    [ "$attempt" -lt 6 ] || fail "Couldn't give eocalert-run access to $secret: try again later."
    sleep 10
  done
done

echo "Done: $PROJECT is ready. Next: cloud/gcp/deploy.sh $environment"
