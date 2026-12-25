#!/usr/bin/env bash
# Send a new version of EOCAlert to one environment on Google Cloud: build the
# image, run the migrations, then start the new version.
#   cloud/gcp/deploy.sh stg        # try it on staging first (using stg.env)
#   cloud/gcp/deploy.sh prd        # then production (using prd.env)
#   cloud/gcp/deploy.sh demo-prd   # another install (using demo-prd.env)
# Reads cloud/gcp/<name>.env. Needs gcloud, signed in: the image is built on
# Cloud Build, not on this computer. Run setup.sh once before the first deploy.
#
# Never run two deploys to the same environment at once: they share one job
# (eocalert-manage, also used by manage.sh), and the older code could end up on
# the newer database.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../.."

# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings deploy.sh "${1:-}" PROJECT_ID REGION DATABASE_SERVICE
check_tools

service=eocalert
job=eocalert-manage
version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
[ -z "$changes" ] || version="$version-dirty"
image="$REGION-docker.pkg.dev/$PROJECT_ID/eocalert/eocalert:$version"

# gcloud projects describe <project>: the project's details.
#   --format='value(projectNumber)'   print only its number
number="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')" ||
  fail "Couldn't read $PROJECT_ID: check the project ID in $settings."

# Cloud Run's own address, known before the first deploy.
run_host="$service-$number.$REGION.run.app"
hosts="$run_host${HOST:+,$HOST}"
origins="https://$run_host${HOST:+,https://$HOST}"

# With Cloud SQL, Cloud Run attaches the instance and reaches it through a local
# socket under /cloudsql, as the user setup.sh made. With Neon, sql stays empty.
database="$DATABASE_HOST"
sql=""
if [ "$DATABASE_SERVICE" = cloud_sql ]; then
  connection="$PROJECT_ID:$REGION:eocalert"
  DATABASE_HOST="/cloudsql/$connection"
  DATABASE_USER=eocalert
  database="the Cloud SQL instance eocalert"
  sql="--set-cloudsql-instances=$connection"
fi

# gcloud run services describe <service>: fails if it doesn't exist yet, which
# means this is the first deploy.
#   "$r" "$p"   the region and project
first=""
gcloud run services describe "$service" "$r" "$p" >/dev/null 2>&1 || first=yes

# With load_balancer: whether it's in front yet, meaning load_balancer.sh made the
# IP address and the certificate is ACTIVE. Until then, the app is reached at its own
# run.app address, and accepts requests from anywhere. Once it's in front, the load
# balancer adds a second address to X-Forwarded-For, so TRUSTED_PROXY_COUNT is 2.
# The two change together: with 2 while run.app is open, visitors could fake their
# address there.
# gcloud compute addresses describe <address>: fails if it doesn't exist.
# gcloud certificate-manager certificates describe <name>: prints its state.
#   --quiet                          never ask, such as to turn on Compute Engine
#   --location                       the region
#   --format='value(managed.state)'  print only the state
#   "$r" "$p"                        the region and project
address="https://${HOST:-$run_host}"
ingress=all
proxies=1
not_active=""
if [ "$DOMAIN_ROUTING" = load_balancer ]; then
  if ! gcloud compute addresses describe eocalert --quiet "$r" "$p" >/dev/null 2>&1; then
    address="https://$run_host"
  elif [ "$(gcloud certificate-manager certificates describe eocalert --quiet --location="$REGION" \
    --format='value(managed.state)' "$p" 2>/dev/null)" = ACTIVE ]; then
    ingress=internal-and-cloud-load-balancing
    proxies=2
  else
    address="https://$run_host"
    not_active=yes
  fi
fi

cat <<EOF
EOCAlert deploy to $PROJECT_ID, in $REGION, as $account

It will:
  1. upload this folder, on branch ${branch:-(none)}, and build it on Cloud Build as version $version
  2. run the migrations on the $environment database ($database)
  3. if they succeed, start the new version at $address

EOF
[ -z "$not_active" ] ||
  printf "WARNING: THE CERTIFICATE ISN'T ACTIVE, OR GCLOUD COULDN'T CHECK IT, SO RUN.APP STAYS OPEN.\n\n"
confirm

# The app's settings, the same for the migrations and the service. The secrets come
# from Secret Manager instead. A file, because some values contain commas.
settings_file="$(mktemp)"

# trap: delete the file however the script ends, even after Ctrl-C.
trap 'rm -f "$settings_file"' EXIT

cat >"$settings_file" <<EOF
APP_ENV: "$mode"
ALLOWED_HOSTS: "$hosts"
CSRF_TRUSTED_ORIGINS: "$origins"
TRUSTED_PROXY_COUNT: "$proxies"
DATABASE_NAME: "eocalert"
DATABASE_USER: "$DATABASE_USER"
DATABASE_HOST: "$DATABASE_HOST"
EOF

# Each secret's newest version, pinned, so every copy of the service uses the
# same one: a new version takes effect at the next deploy.
# gcloud secrets versions list <secret>: the secret's versions.
#   --filter=state:ENABLED              only the ones that can be used
#   --sort-by=~createTime               newest first (~ reverses the order)
#   --limit=1                           only the first
#   --format='value(name.basename())'   print only its number
#   "$p"                                the project
newest() {
  gcloud secrets versions list "$1" --filter=state:ENABLED --sort-by=~createTime \
    --limit=1 --format='value(name.basename())' "$p"
}

key_version="$(newest secret-key)"
password_version="$(newest database-password)"
[ -n "$key_version" ] && [ -n "$password_version" ] ||
  fail "Couldn't find the secrets: run cloud/gcp/setup.sh $environment, or add a version in Secret Manager."

secrets="SECRET_KEY=secret-key:$key_version,DATABASE_PASSWORD=database-password:$password_version"

step "Building version $version on Cloud Build"
echo "This takes a few minutes. The build's lines show here as it runs."

# gcloud builds submit: upload this folder (without what .gitignore lists) and build
# the image on Google's servers, with the steps in cloudbuild.yaml. Untracked files
# that .gitignore doesn't list are uploaded too, and kept for 30 days: keep database
# dumps and exports out of this folder. Deploying needs Service Account User on
# eocalert-build (project owners have it).
#   --config                    the steps: build with BuildKit, then store the image
#   --substitutions             the image's name and version, as _IMAGE
#   --region                    build in the region, next to the images
#   --service-account           build as eocalert-build, which setup.sh made
#   --gcs-source-staging-dir    upload the code to the build storage
#   --gcs-log-dir               keep the build logs there too
#   "$p"                        the project
#   .                           build from this folder
run gcloud builds submit --config=cloud/gcp/cloudbuild.yaml --substitutions=_IMAGE="$image" --region="$REGION" \
  --service-account="projects/$PROJECT_ID/serviceAccounts/$builder" \
  --gcs-source-staging-dir="gs://$builds/source" --gcs-log-dir="gs://$builds/logs" "$p" . ||
  fail "The build failed, so the app wasn't changed. If setup.sh hasn't been run since Cloud Build was added, run it first."

step "Running the migrations"
# gcloud run jobs deploy <job>: create or update the job that runs the migrations,
# and manage.sh's commands, with the new version.
#   --image                         the new version
#   --service-account               run as eocalert-run
#   --env-vars-file                 the settings, from the file above
#   --set-secrets                   the secrets, from Secret Manager
#   --set-cloudsql-instances        with Cloud SQL only: attach the instance
#   --command=python                the program to run
#   --args=manage.py,migrate,...    Django's migrate, without asking questions (--noinput)
#   --tasks=1                       one copy
#   --max-retries=0                 don't retry: a failed migration needs a person
#   --task-timeout=10m              stop it after 10 minutes
#   "$r" "$p"                       the region and project
run gcloud run jobs deploy "$job" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" ${sql:+"$sql"} \
  --command=python --args=manage.py,migrate,--noinput \
  --tasks=1 --max-retries=0 --task-timeout=10m "$r" "$p"

# gcloud run jobs execute <job>: run the migrations now.
#   --wait      until they finish, and fail if they fail
#   "$r" "$p"   the region and project
run gcloud run jobs execute "$job" --wait "$r" "$p" ||
  fail "The migrations failed, so the new version wasn't started. Any that finished stay applied.${sql:+ Check that the Cloud SQL instance is running: to start it again, run cloud/gcp/start.sh $environment.}"

step "Starting version $version"
# gcloud run deploy <service>: start the new version.
#   --image                  the new version
#   --service-account        run as eocalert-run
#   --env-vars-file          the settings, from the file above
#   --set-secrets            the secrets, from Secret Manager
#   --set-cloudsql-instances with Cloud SQL only: attach the instance
#   --no-invoker-iam-check   public, since EOCAlert does its own sign-in
#   --ingress                all, or only through the load balancer once it's in front
#   --min-instances          the fewest copies: 0 scales to zero when unused
#   --max-instances          the most copies, to cap the cost
#   --cpu=1                  one processor per copy
#   --memory=512Mi           memory per copy
#   --cpu-boost              more processor while starting, so it starts faster
#   "$r" "$p"                the region and project
run gcloud run deploy "$service" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" ${sql:+"$sql"} \
  --no-invoker-iam-check --ingress="$ingress" --min-instances="$MIN_INSTANCES" --max-instances="$MAX_INSTANCES" \
  --cpu=1 --memory=512Mi --cpu-boost "$r" "$p" ||
  fail "The migrations were applied, but the new version didn't start: the previous one still serves."

# gcloud run services update-traffic <service>: all traffic to the new version,
# even after a rollback.
#   --to-latest     the newest version
#   --format=none   print nothing when it works
#   "$r" "$p"       the region and project
run gcloud run services update-traffic "$service" --to-latest --format=none "$r" "$p"

echo "Done: version $version is live at $address"
[ -z "$first" ] || printf '\nFirst deploy: if there is no Django superuser yet, create one with\ncloud/gcp/manage.sh %s createsuperuser\n' "$environment"
