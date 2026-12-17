#!/usr/bin/env bash
# Set up one environment on Google Cloud: everything EOCAlert needs before its
# first deploy. Safe to run again: it skips what already exists.
#   cloud/gcp/setup.sh prd
#   cloud/gcp/setup.sh stg
# Reads cloud/gcp/<environment>.env (copy <environment>.env.example first).
# Needs gcloud, signed in (gcloud auth login), and the eocalert image built
# (scripts/build.sh), which makes the secret key.
#
# Done by hand first, once (see the book, Chapter 27): the Google Cloud account
# with 2-Step Verification, the billing account and budget alert, the project,
# and linking the project to billing. With Neon, also the Neon project.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DOCKER_CLI_HINTS=false

environment="${1:-}"
settings="cloud/gcp/$environment.env"
if [ -z "$environment" ] || [ ! -f "$settings" ]; then
  echo "Usage: cloud/gcp/setup.sh prd|stg, with cloud/gcp/<environment>.env filled in." >&2
  exit 1
fi
PROJECT=""
REGION=""
DATABASE=""
# shellcheck source=/dev/null
. "$settings"
if [ -z "$PROJECT" ] || [ -z "$REGION" ] || [ -z "$DATABASE" ]; then
  echo "Set PROJECT, REGION and DATABASE in $settings." >&2
  exit 1
fi
# A guard against a wrong or copied project ID: EOCAlert's projects are named for it.
case "$PROJECT" in
  *eocalert*) ;;
  *)
    echo "$PROJECT doesn't look like an EOCAlert project: its ID must contain \"eocalert\"." >&2
    exit 1
    ;;
esac

# Every command names its project and region: never gcloud's default project.
p="--project=$PROJECT"
step() { printf '\n== %s\n' "$*"; }

account="$(gcloud config get account 2>/dev/null)"
if [ -z "$account" ]; then
  echo "Sign in first: gcloud auth login" >&2
  exit 1
fi

cat <<EOF
EOCAlert setup for $PROJECT, in $REGION, as $account

It will:
  1. turn on Cloud Run, Artifact Registry, Secret Manager and Cloud Build
  2. create image storage named eocalert, keeping the 3 newest images
  3. create the secrets secret-key and database-password ($DATABASE)
  4. create the account eocalert-run, which can read only those two secrets

It skips what already exists, and deletes nothing.
EOF
read -r -p "Continue? (y/N) " answer
if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
  echo "Stopped. Nothing was changed."
  exit 1
fi

step "Checking the billing for $PROJECT"
if [ "$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)')" != "True" ]; then
  echo "$PROJECT isn't linked to a billing account. Link it in the Google Cloud console" >&2
  echo "(Billing, then Link a billing account), then run this again." >&2
  exit 1
fi
echo "Billing is linked."

step "Turning on Cloud Run, Artifact Registry, Secret Manager and Cloud Build"
gcloud services enable run.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com cloudbuild.googleapis.com "$p"

step "Image storage: the eocalert repository in $REGION"
if gcloud artifacts repositories describe eocalert --location="$REGION" "$p" >/dev/null 2>&1; then
  echo "Already there."
else
  gcloud artifacts repositories create eocalert --repository-format=docker \
    --location="$REGION" --description="EOCAlert container images" "$p"
fi
# Keep the 3 newest images and delete the rest, to stay within the free storage.
gcloud artifacts repositories set-cleanup-policies eocalert --location="$REGION" \
  --policy=cloud/gcp/cleanup-policy.json --no-dry-run "$p" >/dev/null
echo "Keeps the 3 newest images."

# Creates a secret from what's piped in, unless it exists. Never prints the value.
create_secret() {
  gcloud secrets create "$1" --data-file=- --replication-policy=user-managed \
    --locations="$REGION" "$p" >/dev/null
  echo "Created."
}
has_secret() { gcloud secrets describe "$1" "$p" >/dev/null 2>&1; }

step "Secret: secret-key, Django's signing key"
if has_secret secret-key; then
  echo "Already there. To replace it, add a new version (everyone is signed out once)."
else
  if ! docker image inspect eocalert >/dev/null 2>&1; then
    echo "Build the image first: scripts/build.sh" >&2
    exit 1
  fi
  docker run --rm eocalert python -c \
    "from django.core.management.utils import get_random_secret_key as k; print(k(), end='')" \
    | create_secret secret-key
fi

step "Secret: database-password ($DATABASE)"
if has_secret database-password; then
  echo "Already there."
elif [ "$DATABASE" = "neon" ]; then
  echo "In Neon: Connect, choose this environment's branch, the eocalert database and"
  echo "the neondb_owner role, then Show password, and copy only the password."
  read -rs -p "Paste the password (it won't show): " password
  echo
  if [ -z "$password" ]; then
    echo "No password given." >&2
    exit 1
  fi
  printf %s "$password" | create_secret database-password
  unset password
else
  echo "DATABASE=$DATABASE isn't supported yet: only neon. Cloud SQL comes later." >&2
  exit 1
fi

step "The account Cloud Run runs as: eocalert-run"
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
if gcloud iam service-accounts describe "$runner" "$p" >/dev/null 2>&1; then
  echo "Already there."
else
  gcloud iam service-accounts create eocalert-run --display-name="EOCAlert on Cloud Run" "$p"
fi
# It may read these two secrets, and nothing else.
for secret in secret-key database-password; do
  gcloud secrets add-iam-policy-binding "$secret" --member="serviceAccount:$runner" \
    --role=roles/secretmanager.secretAccessor "$p" >/dev/null
done
echo "It can read secret-key and database-password."

printf '\nDone: %s is ready for its first deploy.\n' "$PROJECT"
