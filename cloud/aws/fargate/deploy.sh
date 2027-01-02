#!/usr/bin/env bash
# Send a new version of EOCAlert to one install on AWS Fargate: build the image, run
# the migrations, then start the new version.
#   cloud/aws/fargate/deploy.sh aws-fargate-stg    # the install in local-terraform/aws-fargate-stg/
# Needs aws, signed in, and Terraform. The image is built on CodeBuild, not on this
# computer. The install's settings come from Terraform: to change one, edit its main.tf
# and run cloud/terraform.sh <install> apply, with no deploy.
#
# An image has labels: its version, "next" for the newest build, and "live" for the
# one people use. The migrations run "next", and the app runs "live".
#
# If it stops before "Done", run it again: "live" may be on a version that didn't start.
#
# Never run two deploys to the same install at once: they share those labels, and the
# older code could end up on the newer database.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/aws/fargate/_common.sh
. cloud/aws/fargate/_common.sh
install="${1:-}"
[ -n "$install" ] || fail "Usage: cloud/aws/fargate/deploy.sh <install>, such as: cloud/aws/fargate/deploy.sh aws-fargate-stg"
load_settings "$install"
[ "$RUNNING" != false ] || fail "$install is paused. Start it first: cloud/aws/fargate/start.sh $install"

version="$(date -u +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD)"
[ -z "$(git status --porcelain)" ] || version="$version-dirty"

cat <<END
EOCAlert deploy to $install ($MODE), in $REGION, as $account

It will:
  1. upload this folder and build it on CodeBuild, as version $version
  2. run the migrations on the live database
  3. if they succeed, start the new version at $ADDRESS

END
confirm

step "Uploading the code"
folder="$(mktemp -d)"

# trap: delete the zip file however the script ends.
trap 'rm -rf "$folder"' EXIT

# git ls-files: the files to upload: this folder, without what .gitignore lists.
# Untracked files that .gitignore doesn't list are uploaded too, and kept for 30 days:
# keep database dumps and exports out of this folder.
#   -c core.quotePath=false   show accents in file names as they are
#   --cached                  the files git knows
#   --others                  and the untracked ones
#   --exclude-standard        without what .gitignore lists
# zip: put them in one file.
#   -q   don't list them
#   -@   read their names from the pipe
git -c core.quotePath=false ls-files --cached --others --exclude-standard | zip -q -@ "$folder/source.zip"

# aws s3 cp <file> <place>: upload it to the build storage.
#   --only-show-errors   no progress lines
#   "$p" "$r"            the account and region
run aws s3 cp "$folder/source.zip" "s3://$BUILDS/source.zip" --only-show-errors "$p" "$r"

step "Building version $version on CodeBuild (a few minutes)"
# aws codebuild start-build: build the image, with the steps in buildspec.yml.
#   --project-name                      the build project Terraform made
#   --environment-variables-override    the version, as VERSION
#   --query build.id                    give back only the build's ID
#   --output text                       without quotes
#   "$p" "$r"                           the account and region
build="$(run aws codebuild start-build --project-name eocalert \
  --environment-variables-override "name=VERSION,value=$version" \
  --query build.id --output text "$p" "$r")"

# aws codebuild batch-get-builds: ask every 10 seconds how the build is doing.
#   --ids           the build
#   --query         only its status
#   --output text   without quotes
#   "$p" "$r"       the account and region
status=IN_PROGRESS
while [ "$status" = IN_PROGRESS ]; do
  sleep 10
  status="$(aws codebuild batch-get-builds --ids "$build" --query 'builds[0].buildStatus' --output text "$p" "$r")"
done
[ "$status" = SUCCEEDED ] ||
  fail "The build failed, so the app wasn't changed. To see why: aws logs tail eocalert-build --since 1h $p $r"

step "Running the migrations"
# aws ecs run-task: start one copy of the new version, which only runs the migrations.
#   --cluster, --task-definition   what Terraform made for them
#   --launch-type                  on Fargate
#   --network-configuration        in the app's network, with its firewall rules
#   --query, --output text         give back only the copy's ID
#   "$p" "$r"                      the account and region
task="$(run aws ecs run-task --cluster eocalert --task-definition eocalert-migrate --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[$SUBNETS],securityGroups=[$SECURITY_GROUP],assignPublicIp=ENABLED}" \
  --query 'tasks[0].taskArn' --output text "$p" "$r")"

# aws ecs wait tasks-stopped: wait until it ends, for 10 minutes at most.
#   --cluster, --tasks   the copy
#   "$p" "$r"            the account and region
run aws ecs wait tasks-stopped --cluster eocalert --tasks "$task" "$p" "$r" ||
  fail "The migrations didn't start, or didn't finish in 10 minutes, so the new version wasn't started. If they started, they may still be running."

# aws logs tail <group>: show what the migrations printed.
#   --log-stream-names   only this copy's lines (its ID is what follows the last /)
#   --since              from the last 30 minutes
#   --format short       the time and the text
#   "$p" "$r"            the account and region
aws logs tail eocalert --log-stream-names "eocalert/eocalert/${task##*/}" --since 30m --format short "$p" "$r" || true

# aws ecs describe-tasks: did they succeed? 0 means yes.
#   --cluster, --tasks       the copy
#   --query, --output text   only its result
#   "$p" "$r"                the account and region
result="$(aws ecs describe-tasks --cluster eocalert --tasks "$task" \
  --query 'tasks[0].containers[0].exitCode' --output text "$p" "$r")"
[ "$result" = 0 ] ||
  fail "The migrations failed, so the new version wasn't started. Any that finished stay applied. Is the database running?"

step "Starting version $version"

# Prints an image's description (its manifest), or None if no image has that label.
#   image_with <label>
image_with() {
  # aws ecr batch-get-image: find an image in the image storage.
  #   --repository-name        the image storage
  #   --image-ids              the label to look for
  #   --query, --output text   only the description
  #   "$p" "$r"                the account and region
  aws ecr batch-get-image --repository-name eocalert --image-ids "imageTag=$1" \
    --query 'images[0].imageManifest' --output text "$p" "$r"
}

# Moves the label "live" to an image.
#   make_live <the image's description>
make_live() {
  # aws ecr put-image: store the description again under another label. The image
  # itself isn't copied.
  #   --repository-name   the image storage
  #   --image-tag         the label
  #   --image-manifest    the image's description
  #   "$p" "$r"           the account and region
  aws ecr put-image --repository-name eocalert --image-tag live --image-manifest "$1" "$p" "$r" >/dev/null
}

previous="$(image_with live)"
make_live "$(image_with next)"

# aws ecs update-service: start new copies, with the image that is now "live".
#   --cluster, --service       the app
#   --force-new-deployment     even though its settings haven't changed
#   --desired-count            how many copies (none run before the first deploy)
#   --query, --output text     give back only this start's ID
#   "$p" "$r"                  the account and region
deployment="$(run aws ecs update-service --cluster eocalert --service eocalert --force-new-deployment \
  --desired-count "$DESIRED_COUNT" --query "service.deployments[?status=='PRIMARY'].id | [0]" --output text "$p" "$r")"

# aws ecs describe-services: ask every 10 seconds how the start is going. AWS says
# COMPLETED once the new copies answer and the old ones have stopped. After a few
# failed tries, it says FAILED, or goes back to the version before by itself.
#   --cluster, --services     the app
#   --query, --output text    only this start's state
#   "$p" "$r"                 the account and region
state=IN_PROGRESS
while [ "$state" = IN_PROGRESS ]; do
  sleep 10
  state="$(aws ecs describe-services --cluster eocalert --services eocalert \
    --query "services[0].deployments[?id=='$deployment'].rolloutState | [0]" --output text "$p" "$r")"
done
if [ "$state" != COMPLETED ]; then
  [ "$previous" = None ] || make_live "$previous"
  fail "The migrations were applied, but the new version didn't start: the previous one, if any, still serves. To see why: aws logs tail eocalert --since 1h $p $r"
fi

echo "Done: version $version is live at $ADDRESS"
echo "If there's no admin yet, create the first one: cloud/aws/fargate/manage.sh $install createsuperuser"
