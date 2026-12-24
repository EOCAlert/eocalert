#!/usr/bin/env bash
# Set up one environment on Google Cloud, once. Safe to run again: it skips what
# already exists.
#   cloud/gcp/setup.sh stg        # staging (using stg.env)
#   cloud/gcp/setup.sh prd        # production (using prd.env)
#   cloud/gcp/setup.sh demo-prd   # another install (using demo-prd.env)
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in, and openssl, which makes
# the secret key (and, with Cloud SQL, the database password). With Neon, the
# first run needs a terminal, to type the database password.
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
command -v openssl >/dev/null || fail "Install openssl first."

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
  1. turn on Cloud Run, Cloud Build, Artifact Registry, Secret Manager and IAM
  2. create image storage named eocalert, keeping only the 10 newest images, and
     build storage named $builds, for the uploaded code and the build logs
$database_plan
  5. create the account eocalert-build, which can only read and write the build
     storage, add images and write logs

It skips what already exists. The only things it deletes are images older than
the 10 newest, and build uploads and logs after 30 days.

EOF
branch="$(git branch --show-current)"
[ "$branch" = main ] || printf 'WARNING: SETTING UP FROM BRANCH %s, NOT MAIN.\n\n' "${branch:-(none)}"
[ -z "$(git status --porcelain cloud/gcp)" ] || printf "WARNING: cloud/gcp HAS UNCOMMITTED CHANGES. THEY'LL BE USED.\n\n"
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
#   cloudbuild.googleapis.com         Cloud Build, which builds the images
#   artifactregistry.googleapis.com   Artifact Registry, which stores the images
#   secretmanager.googleapis.com      Secret Manager, which keeps the secrets
#   iam.googleapis.com                IAM, the accounts and their permissions
#   "$p"                              the project
run gcloud services enable run.googleapis.com cloudbuild.googleapis.com \
  artifactregistry.googleapis.com secretmanager.googleapis.com iam.googleapis.com "$p"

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

step "Build storage: $builds, in $REGION"
# gcloud storage buckets describe <bucket>: fails if it doesn't exist yet.
#   "$p"   the project
if gcloud storage buckets describe "gs://$builds" "$p" >/dev/null 2>&1; then
  already
else
  # gcloud storage buckets create <bucket>: where deploy.sh uploads the code to
  # build, and where the build logs go, a few MB a build.
  #   --location                       the region, next to the images
  #   --uniform-bucket-level-access    permissions for the whole bucket, not per file
  #   --public-access-prevention       never readable by the public
  #   "$p"                             the project
  run gcloud storage buckets create "gs://$builds" --location="$REGION" \
    --uniform-bucket-level-access --public-access-prevention "$p"
fi

# gcloud storage buckets update <bucket>: the rule for deleting old files. Uploads
# and logs go after 30 days, so a file uploaded by mistake doesn't stay.
#   --lifecycle-file   the rule, in builds-lifecycle.json
#   --format=none      print nothing when it works
#   "$p"               the project
run gcloud storage buckets update "gs://$builds" --lifecycle-file=cloud/gcp/builds-lifecycle.json \
  --format=none "$p"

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

# gcloud iam service-accounts describe, then create: make an account, unless it
# already exists.
#   make_account <name>
#   "$p"   the project
make_account() {
  if gcloud iam service-accounts describe "$1@$PROJECT.iam.gserviceaccount.com" "$p" >/dev/null 2>&1; then
    already
  else
    run gcloud iam service-accounts create "$1" "$p"
  fi
}

# A new account can take a minute to be usable, so each permission given to one
# is tried a few times.
#   retry <command>
retry() {
  local attempt
  for attempt in 1 2 3 4 5 6; do
    run "$@" && return
    [ "$attempt" -lt 6 ] || fail "Couldn't give the permission: try again later."
    echo "That didn't work. A new account can take a minute to be usable, so trying again in 10 seconds."
    sleep 10
  done
}

step "Secret: secret-key, Django's signing key"
if has_secret secret-key; then
  already
else
  # openssl rand: random bytes from the system's secure source.
  #   -base64   as letters, digits, + and /
  #   48        bytes, which make 64 characters, the most on one line (openssl
  #             wraps longer output onto a new line)
  key="$(openssl rand -base64 48)"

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
    # openssl rand: random bytes from the system's secure source.
    #   -hex   as digits and a to f only, so nothing needs quoting
    #   32     bytes, which make 64 characters
    password="$(openssl rand -hex 32)"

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
make_account eocalert-run

# gcloud secrets add-iam-policy-binding <secret>: let one account use one secret.
# It may read the two secrets, and nothing else.
#   --member        the account: eocalert-run
#   --role          secretAccessor: read the value, and nothing else
#   --format=none   print nothing when it works
#   "$p"            the project
for secret in secret-key database-password; do
  retry gcloud secrets add-iam-policy-binding "$secret" --member="serviceAccount:$runner" \
    --role=roles/secretmanager.secretAccessor --format=none "$p"
done

if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  # gcloud projects add-iam-policy-binding: let eocalert-run connect to Cloud SQL.
  #   --member        the account: eocalert-run
  #   --role          cloudsql.client: connect, and nothing else
  #   --condition     None: always, with no conditions
  #   --format=none   print nothing when it works
  retry gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$runner" \
    --role=roles/cloudsql.client --condition=None --format=none
fi

# Cloud Build's own account, rather than Google's default one, which would need
# Compute Engine.
step "The account Cloud Build builds as: eocalert-build"
make_account eocalert-build

# gcloud storage buckets add-iam-policy-binding <bucket>: read the uploaded code,
# and write the build logs, in the build storage only.
#   --member        the account: eocalert-build
#   --role          objectUser: read and write files, not change the bucket
#   --format=none   print nothing when it works
#   "$p"            the project
retry gcloud storage buckets add-iam-policy-binding "gs://$builds" --member="serviceAccount:$builder" \
  --role=roles/storage.objectUser --format=none "$p"

# gcloud storage buckets add-iam-policy-binding <bucket>: see the build storage's
# settings, which Cloud Build checks before it starts.
#   --member        the account: eocalert-build
#   --role          bucketViewer: see the bucket's settings, not change them
#   --format=none   print nothing when it works
#   "$p"            the project
retry gcloud storage buckets add-iam-policy-binding "gs://$builds" --member="serviceAccount:$builder" \
  --role=roles/storage.bucketViewer --format=none "$p"

# gcloud artifacts repositories add-iam-policy-binding eocalert: add images to the
# image storage only.
#   --location      the region it's in
#   --member        the account: eocalert-build
#   --role          writer: add images, not delete them
#   --format=none   print nothing when it works
#   "$p"            the project
retry gcloud artifacts repositories add-iam-policy-binding eocalert --location="$REGION" \
  --member="serviceAccount:$builder" --role=roles/artifactregistry.writer --format=none "$p"

# gcloud projects add-iam-policy-binding: write the build's lines to Cloud Logging.
#   --member        the account: eocalert-build
#   --role          logWriter: write logs, not read them
#   --condition     None: always, with no conditions
#   --format=none   print nothing when it works
retry gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$builder" \
  --role=roles/logging.logWriter --condition=None --format=none

echo "Done: $PROJECT is ready. Next: cloud/gcp/deploy.sh $environment"
