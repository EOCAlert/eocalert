#!/usr/bin/env bash
# Set up one environment on Google Cloud, once. Safe to run again: it skips what
# already exists.
#   cloud/gcp/setup.sh stg
#   cloud/gcp/setup.sh prd
#   cloud/gcp/setup.sh demo-prd  another install, from demo-prd.env
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in, and the eocalert
# image built (scripts/build.sh), in which the secret key (and, with Cloud SQL, the
# database password) are made. With Neon, the first run needs a terminal, to type the
# database password.
#
# Done by hand first: turn on 2-Step Verification for your Google Account,
# create a billing account and set a budget alert, then create the Google
# Cloud project and link it to the billing account. If you will be using
# Neon for the database, set up the Neon project and a branch named after
# the Google Cloud project.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings setup.sh "${1:-}" PROJECT REGION DATABASE_SERVICE
check_tools

if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  database_plan="  3. turn on Cloud SQL Admin, create the Cloud SQL instance eocalert (Postgres 18,
     $DATABASE_TIER), its eocalert database and user, and the secrets secret-key
     and database-password
  4. create the account eocalert-run, which can read only those two secrets and
     connect to Cloud SQL"
else
  database_plan="  3. create the secrets secret-key and database-password (from Neon)
  4. create the account eocalert-run, which can read only those two secrets"
fi
cat <<EOF
EOCAlert setup for $PROJECT, in $REGION, as $account

It will:
  1. turn on Cloud Run, Artifact Registry, Secret Manager and IAM
  2. create image storage named eocalert, keeping only the 10 newest images
$database_plan

It skips what already exists. The only thing it deletes is images older than
the 10 newest.

EOF
confirm

step "Checking the billing"
# gcloud billing projects describe <project>: the project's billing link.
#   --format='value(billingEnabled)'   print only True or False
billing="$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)')" ||
  fail "Couldn't read $PROJECT: check the project ID in $settings."
[ "$billing" = True ] || fail "Link $PROJECT to a billing account in the console, then run this again."
done_step "Linked."

step "Turning on the services"
# gcloud services enable: turn on the Google Cloud services EOCAlert uses.
#   run.googleapis.com                Cloud Run, which runs EOCAlert
#   artifactregistry.googleapis.com   Artifact Registry, which stores the images
#   secretmanager.googleapis.com      Secret Manager, which keeps the secrets
#   iam.googleapis.com                IAM, the accounts and their permissions
#   "$p"                              the project
run gcloud services enable run.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com iam.googleapis.com "$p"

step "Image storage: eocalert, in $REGION"
# gcloud artifacts repositories describe eocalert: fails if it doesn't exist yet.
#   --location   the region it's in
#   "$p"         the project
if gcloud artifacts repositories describe eocalert --location="$REGION" "$p" >/dev/null 2>&1; then
  already
else
  # gcloud artifacts repositories create eocalert: storage for the images.
  #   --repository-format=docker   it holds Docker images
  #   --location                   the region, next to Cloud Run
  #   "$p"                         the project
  run gcloud artifacts repositories create eocalert --repository-format=docker \
    --location="$REGION" "$p"
fi
# gcloud artifacts repositories set-cleanup-policies eocalert: the rule for deleting
# old images. The 10 newest stay, so going back still works, within the free storage.
#   --location      the region it's in
#   --policy        the rule, in cleanup-policy.json
#   --no-dry-run    apply it (a dry run only reports what it would delete)
#   --format=none   print nothing when it works
#   "$p"            the project
run gcloud artifacts repositories set-cleanup-policies eocalert --location="$REGION" \
  --policy=cloud/gcp/cleanup-policy.json --no-dry-run --format=none "$p"

# gcloud secrets create <name>: a new secret, with what's piped in as its value.
#   --data-file=-                       read the value from the pipe, never the command line
#   --replication-policy=user-managed   keep it only in the locations below
#   --locations                         the region
#   "$p"                                the project
store_secret() {
  run gcloud secrets create "$1" --data-file=- --replication-policy=user-managed \
    --locations="$REGION" "$p"
}
# gcloud secrets describe <name>: fails if it doesn't exist yet.
#   "$p"   the project
has_secret() { gcloud secrets describe "$1" "$p" >/dev/null 2>&1; }

step "Secret: secret-key, Django's signing key"
if has_secret secret-key; then
  already
else
  # docker image inspect eocalert: fails if the image isn't built.
  docker image inspect eocalert >/dev/null 2>&1 || fail "Start Docker and build the image first: scripts/build.sh"
  # docker run eocalert python: Django makes the key, in a throwaway container.
  #   --rm             delete the container afterwards
  #   --network=none   no network, so the key can't be sent anywhere
  #   -c               run this Python code
  key="$(docker run --rm --network=none eocalert python -c \
    "from django.core.management.utils import get_random_secret_key as k; print(k(), end='')")"
  [ "${#key}" -ge 50 ] || fail "Couldn't make the secret key. Nothing was stored."
  printf %s "$key" | store_secret secret-key
  unset key
fi

if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  step "Database: Cloud SQL instance eocalert, in $REGION ($DATABASE_TIER)"
  # gcloud services enable: turn on Cloud SQL's admin service.
  #   sqladmin.googleapis.com   Cloud SQL Admin, which creates and manages the instance
  #   "$p"                      the project
  run gcloud services enable sqladmin.googleapis.com "$p"
  # gcloud sql instances describe eocalert: fails if it doesn't exist yet.
  #   "$p"   the project
  if gcloud sql instances describe eocalert "$p" >/dev/null 2>&1; then
    already
  else
    echo "Creating the instance takes 5 to 10 minutes. If gcloud stops waiting, run this again in a few minutes."
    # gcloud sql instances create eocalert: the Postgres server.
    #   --database-version=POSTGRES_18   the same Postgres as on your computer
    #   --edition=enterprise             the edition that offers the small tiers
    #   --tier                           its size, from DATABASE_TIER
    #   --region                         the region, next to Cloud Run
    #   --storage-size=10                10 GB, the smallest; it grows by itself if needed
    #   --backup-start-time=07:00        a backup every night at 07:00 UTC (2 or 3 a.m. Eastern)
    #   --deletion-protection            it can't be deleted until this is turned off
    #   --ssl-mode=ENCRYPTED_ONLY        refuse unencrypted connections (Cloud Run's are encrypted)
    #   "$p"                             the project
    run gcloud sql instances create eocalert --database-version=POSTGRES_18 \
      --edition=enterprise --tier="$DATABASE_TIER" --region="$REGION" \
      --storage-size=10 --backup-start-time=07:00 --deletion-protection \
      --ssl-mode=ENCRYPTED_ONLY "$p"
  fi

  step "Database: eocalert, in the instance"
  # gcloud sql databases describe eocalert: fails if it doesn't exist yet.
  #   --instance   the instance it's in
  #   "$p"         the project
  if gcloud sql databases describe eocalert --instance=eocalert "$p" >/dev/null 2>&1; then
    already
  else
    # gcloud sql databases create eocalert: the database EOCAlert uses.
    #   --instance   the instance it goes in
    #   "$p"         the project
    run gcloud sql databases create eocalert --instance=eocalert "$p"
  fi

  step "Database user eocalert, and its password: database-password"
  # A secret left from Neon skips making the user: delete it first when switching to Cloud SQL.
  if has_secret database-password; then
    already
  else
    # docker image inspect eocalert: fails if the image isn't built.
    docker image inspect eocalert >/dev/null 2>&1 || fail "Start Docker and build the image first: scripts/build.sh"
    # A long random password, made in a throwaway container, as for the secret key.
    #   --rm             delete the container afterwards
    #   --network=none   no network, so the password can't be sent anywhere
    #   -c               run this Python code
    password="$(docker run --rm --network=none eocalert python -c \
      "import secrets; print(secrets.token_urlsafe(32), end='')")"
    [ "${#password}" -ge 40 ] || fail "Couldn't make the password. Nothing was stored."
    # The password goes to gcloud in a private temporary file, never on the command line.
    flags="$(umask 077 && mktemp)"
    # trap: delete the file however the script ends, even after Ctrl-C.
    trap 'rm -f "$flags"' EXIT
    printf -- "--password: '%s'\n" "$password" >"$flags"
    # gcloud sql users list: the instance's users, to see whether eocalert exists
    # (from an earlier run that stopped before storing the secret).
    #   --instance                 the instance
    #   --filter=name=eocalert     only that user
    #   --format='value(name)'     print only its name
    #   "$p"                       the project
    if [ -z "$(gcloud sql users list --instance=eocalert --filter=name=eocalert \
      --format='value(name)' "$p")" ]; then
      action=create
    else
      action=set-password
    fi
    # gcloud sql users create (or set-password) eocalert: the user EOCAlert signs in as.
    #   --instance     the instance it belongs to
    #   --flags-file   read the password from the file above
    #   "$p"           the project
    run gcloud sql users "$action" eocalert --instance=eocalert --flags-file="$flags" "$p" ||
      fail "Couldn't $action the user eocalert. Nothing was stored."
    printf %s "$password" | store_secret database-password
    unset password
  fi
else
  step "Secret: database-password"
  if has_secret database-password; then
    already
  else
    echo "In Neon: Connect, the $PROJECT branch, the eocalert database, Show password."
    read -rs -p "Paste only the password (it won't show), then press Return: " password </dev/tty ||
      fail "Run this in a terminal to type the password. Nothing was stored."
    echo
    [ -n "$password" ] || fail "No password given. Nothing was stored."
    printf %s "$password" | store_secret database-password
    unset password
  fi
fi

step "The account Cloud Run runs as: eocalert-run"
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
# gcloud iam service-accounts describe <account>: fails if it doesn't exist yet.
#   "$p"   the project
if gcloud iam service-accounts describe "$runner" "$p" >/dev/null 2>&1; then
  already
else
  # gcloud iam service-accounts create eocalert-run: the account Cloud Run runs as.
  #   "$p"   the project
  run gcloud iam service-accounts create eocalert-run "$p"
fi
# gcloud secrets add-iam-policy-binding <secret>: let one account use one secret.
# It may read the two secrets, and nothing else. A new account can take a minute
# to be usable, so this is tried a few times.
#   --member        the account: eocalert-run
#   --role          secretAccessor: read the value, and nothing else
#   --format=none   print nothing when it works
#   "$p"            the project
for secret in secret-key database-password; do
  for attempt in 1 2 3 4 5 6; do
    run gcloud secrets add-iam-policy-binding "$secret" --member="serviceAccount:$runner" \
      --role=roles/secretmanager.secretAccessor --format=none "$p" && break
    [ "$attempt" -lt 6 ] || fail "Couldn't give eocalert-run access to $secret: try again later."
    echo "eocalert-run isn't visible yet, which is normal for a new account. Trying again in 10 seconds."
    sleep 10
  done
done
if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  # gcloud projects add-iam-policy-binding: let eocalert-run connect to Cloud SQL.
  #   --member        the account: eocalert-run
  #   --role          cloudsql.client: connect, and nothing else
  #   --condition     None: always, with no conditions
  #   --format=none   print nothing when it works
  run gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$runner" \
    --role=roles/cloudsql.client --condition=None --format=none
fi

echo "Done: $PROJECT is ready. Next: cloud/gcp/deploy.sh $environment"
