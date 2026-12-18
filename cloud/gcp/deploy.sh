#!/usr/bin/env bash
# Send a new version of EOCAlert to one environment on Google Cloud: build the
# image, run the migrations, then start the new version.
#   cloud/gcp/deploy.sh stg     try it on staging first
#   cloud/gcp/deploy.sh prd
# Reads cloud/gcp/<environment>.env. Run setup.sh once before the first deploy.
# Needs gcloud, signed in, and Docker running.
#
# Never run two deploys to the same environment at once. The script notices most
# overlaps and steps aside, but a short window remains, in which an older version
# could start on a newer database.
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=cloud/gcp/_common.sh
. cloud/gcp/_common.sh
load_settings deploy.sh "${1:-}" PROJECT REGION DATABASE DATABASE_HOST DATABASE_USER \
  LANGUAGE_CODE TIME_ZONE
check_tools docker

# The names everything is known by.
service=eocalert
job=eocalert-migrate
runner="eocalert-run@$PROJECT.iam.gserviceaccount.com"
registry="$REGION-docker.pkg.dev"
version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
changes="$(git status --porcelain)"
commit="$(git rev-parse HEAD)"
if [ "$environment" = prd ]; then
  # Production only runs reviewed code that anyone can find again: a commit on
  # main, on GitHub, with nothing left uncommitted. Try anything else on stg.
  if [ -n "$changes" ]; then
    echo "This folder has changes that aren't committed. Production only runs code that's" >&2
    echo "merged into main on GitHub: commit, open a pull request, and merge it first." >&2
    exit 1
  fi
  # main on EOCAlert's own repository on GitHub, not a fork or another copy. The
  # host may be an SSH alias that starts with github.com, such as github.com-eocalert.
  case "$(git remote get-url origin)" in
    *github.com*[:/]EOCAlert/eocalert | *github.com*[:/]EOCAlert/eocalert.git) ;;
    *)
      echo "origin isn't EOCAlert/eocalert on GitHub, so this commit can't be checked." >&2
      exit 1
      ;;
  esac
  if ! git fetch --quiet origin main; then
    echo "Couldn't reach GitHub to check that this commit is on main." >&2
    exit 1
  fi
  # The latest main exactly: an older commit would put older code on a database
  # that newer migrations may already have changed.
  if [ "$(git rev-parse HEAD)" != "$(git rev-parse FETCH_HEAD)" ]; then
    echo "This folder isn't on the latest main on GitHub. Production only runs the latest" >&2
    echo "merged code: switch to main and pull, then run this again. To try a branch," >&2
    echo "use: cloud/gcp/deploy.sh stg" >&2
    exit 1
  fi
fi
if [ -n "$changes" ]; then
  # The name says it isn't exactly that commit.
  version="$version-dirty"
fi
image="$registry/$PROJECT/eocalert/eocalert:$version"
if ! number="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"; then
  echo "Couldn't read $PROJECT: check the project ID in $settings." >&2
  exit 1
fi
# Cloud Run's own address for the service, known before the first deploy.
run_host="$service-$number.$REGION.run.app"
hosts="$run_host"
origins="https://$run_host"
if [ -n "$HOST" ]; then
  hosts="$hosts,$HOST"
  origins="$origins,https://$HOST"
fi

# If traffic is pinned to a revision by name, usually after a rollback, this deploy
# moves it all to the new version: say so before asking.
pinned=""
problem="$(mktemp)"
if traffic="$(gcloud run services describe "$service" --flatten='status.traffic[]' \
  --format="value[separator='|'](status.traffic.revisionName,status.traffic.percent,status.traffic.latestRevision)" \
  "$r" "$p" 2>"$problem")"; then
  pinned="$(awk -F'|' '$2 > 0 && $3 != "True" { print $1 " (" $2 "%)" }' <<<"$traffic")"
elif ! grep -q "Cannot find service \[$service\]" "$problem" && [ "$environment" = prd ]; then
  # Not a first deploy: the traffic couldn't be read, so a rollback could go unseen.
  echo "Couldn't read the live service's traffic, so nothing was changed:" >&2
  cat "$problem" >&2
  rm -f "$problem"
  exit 1
fi
rm -f "$problem"

cat <<EOF
EOCAlert deploy to $PROJECT, in $REGION, as $account

It will:
  1. build the image from this folder, as version $version, and upload it
  2. run the migrations on the $environment database ($DATABASE_HOST)
  3. if they succeed, start the new version at https://${HOST:-$run_host}

If the migrations fail, it stops before starting the new version. The running
version keeps serving, though migrations that finished stay applied.

EOF
if [ -n "$pinned" ]; then
  echo "Note: traffic is pinned to this version, usually after a rollback:"
  printf '  %s\n' "$pinned"
  echo "This deploy moves all of it to the new version."
  echo
fi
if [ -n "$changes" ]; then
  echo "Note: this folder has changes that aren't committed. They'll be deployed too."
  echo
fi
confirm

# The settings the app reads, the same for the migrations and the service. None
# are secret: the two secrets come from Secret Manager. Written to a temporary
# file, because some values contain commas.
settings_file="$(mktemp)"
trap 'rm -f "$settings_file"' EXIT
cat >"$settings_file" <<EOF
APP_ENV: "$environment"
ALLOWED_HOSTS: "$hosts"
CSRF_TRUSTED_ORIGINS: "$origins"
TRUSTED_PROXY_COUNT: "1"
DATABASE_NAME: "eocalert"
DATABASE_USER: "$DATABASE_USER"
DATABASE_HOST: "$DATABASE_HOST"
LANGUAGE_CODE: "$LANGUAGE_CODE"
TIME_ZONE: "$TIME_ZONE"
HSTS_SECONDS: "${HSTS_SECONDS:-3600}"
EOF

# Each secret's newest version, by number. With "latest", Cloud Run would look it
# up each time a copy starts, so after a change two copies could use different
# keys. With the number, a change takes effect at the next deploy, for every copy.
newest_version() {
  local found
  found="$(gcloud secrets versions list "$1" --filter=state:ENABLED --sort-by=~createTime \
    --limit=1 --format='value(name.basename())' "$p")" || return 1
  [ -n "$found" ] || return 1
  echo "$found"
}
if ! key_version="$(newest_version secret-key)" ||
  ! password_version="$(newest_version database-password)"; then
  echo "Couldn't find the secrets in $PROJECT: run cloud/gcp/setup.sh $environment first." >&2
  exit 1
fi
secrets="SECRET_KEY=secret-key:$key_version,DATABASE_PASSWORD=database-password:$password_version"

step "Letting Docker upload to $registry"
run gcloud auth configure-docker "$registry" --quiet
done_step "Ready."

# The folder must be what was checked above: not switched to another branch or
# edited while the question waited.
if [ "$(git rev-parse HEAD)" != "$commit" ] || [ "$(git status --porcelain)" != "$changes" ]; then
  echo "This folder changed while waiting for the answer, so nothing was built." >&2
  echo "Run this again." >&2
  exit 1
fi

step "Building version $version for Google's servers, and uploading it"
echo "On an Apple Mac this imitates Google's kind of processor, so it can take 5 to 15 minutes."
echo
# linux/amd64: Google's servers. No attestation, so each upload counts as one
# image in the cleanup policy.
run docker buildx build --platform linux/amd64 --provenance=false --sbom=false \
  --tag "$image" --push .
# From here on, the image is named by its fingerprint (sha256), which always means
# exactly this build, as Google reports it back.
if ! digest="$(gcloud artifacts docker images describe "$image" \
  --format='value(image_summary.digest)' "$p")" || [ -z "$digest" ]; then
  echo "Couldn't find the uploaded image $image." >&2
  exit 1
fi
image="$registry/$PROJECT/eocalert/eocalert@$digest"
echo "Its fingerprint: $digest"
echo
done_step "Uploaded."

# The build read this folder for several minutes: if anything changed meanwhile,
# the image may not match the commit it's named after. Stop before the database.
if [ "$(git rev-parse HEAD)" != "$commit" ] || [ "$(git status --porcelain)" != "$changes" ]; then
  echo "This folder changed during the build, so the image may not match version" >&2
  echo "$version. Nothing else was changed. Run this again without editing meanwhile." >&2
  exit 1
fi

step "Running the migrations"
run gcloud run jobs deploy "$job" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --command=python --args=manage.py,migrate,--noinput \
  --tasks=1 --max-retries=0 --task-timeout=10m "$r" "$p"
printf '$ %s\n' "gcloud run jobs execute $job --wait $r $p"
if ! execution="$(gcloud run jobs execute "$job" --wait --format='value(metadata.name)' "$r" "$p")"; then
  echo
  echo "The migrations failed, so the new version wasn't started. Any that finished stay" >&2
  echo "applied (see the book, Chapter 32). Their log:" >&2
  echo "  gcloud logging read 'resource.type=cloud_run_job AND resource.labels.job_name=$job' --limit=50 $p" >&2
  exit 1
fi
echo "Finished: ${execution:-the migrations}"
echo
# The job is shared, so a deploy started at the same moment could have switched it
# to its own image. Check that this run used this version.
used=""
if [ -n "$execution" ]; then
  used="$(gcloud run jobs executions describe "$execution" \
    --format='value(spec.template.spec.containers[0].image)' "$r" "$p" 2>/dev/null || true)"
fi
if [ -z "$used" ] && [ "$environment" = prd ]; then
  echo "Couldn't confirm which image the migrations used, so the new version wasn't" >&2
  echo "started. Run this again; if it keeps happening, check the job in the console." >&2
  exit 1
elif [ -z "$used" ]; then
  echo "Couldn't check which image the migrations used: make sure no other deploy ran."
  echo
elif [ "$used" != "$image" ]; then
  echo "The migrations ran another version's image ($used), probably because another" >&2
  echo "deploy started at the same time. The new version wasn't started. Run this again" >&2
  echo "once the other deploy has finished." >&2
  exit 1
fi
done_step "Migrated."

# Just before starting: the job must still hold this image. If another deploy
# changed it since, that deploy is newer, so this one steps aside.
current="$(gcloud run jobs describe "$job" \
  --format='value(spec.template.spec.template.spec.containers[0].image)' "$r" "$p" 2>/dev/null || true)"
if [ -n "$current" ] && [ "$current" != "$image" ]; then
  echo "Another deploy has started since the migrations ran, so this version wasn't" >&2
  echo "started: the newer deploy will start its own." >&2
  exit 1
elif [ -z "$current" ] && [ "$environment" = prd ]; then
  echo "Couldn't check the migration job just before starting, so the new version" >&2
  echo "wasn't started. Run this again." >&2
  exit 1
fi

step "Starting version $version"
# Public, because EOCAlert does its own sign-in. Scales to zero when unused, and
# never to more than 2 copies, which keeps costs in check.
if ! run gcloud run deploy "$service" --image="$image" --service-account="$runner" \
  --env-vars-file="$settings_file" --set-secrets="$secrets" \
  --no-invoker-iam-check --min-instances=0 --max-instances=2 \
  --cpu=1 --memory=512Mi --cpu-boost "$r" "$p"; then
  echo "The migrations were applied, but version $version didn't start. The previous" >&2
  echo "version is still serving, on the migrated database: fine as long as every" >&2
  echo "migration still works with it (see the book, Chapter 32). Fix the problem shown" >&2
  echo "above, then run this again." >&2
  exit 1
fi
# A new version normally gets all the traffic, but not if traffic was sent back to
# an older one (a rollback): send it all to this one, the newest.
if ! run gcloud run services update-traffic "$service" --to-latest "$r" "$p"; then
  echo "Version $version started, and the migrations were applied, but traffic is still" >&2
  echo "on an older version. Send it to the new one with:" >&2
  echo "  gcloud run services update-traffic $service --to-latest $r $p" >&2
  exit 1
fi
done_step "Running."

echo "Done: version $version is live at https://${HOST:-$run_host}"
if [ -n "$HOST" ]; then
  echo "Also at Google's own address: https://$run_host"
fi
