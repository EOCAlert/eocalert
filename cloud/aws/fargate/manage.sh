#!/usr/bin/env bash
# Run a Django management command on one install on AWS Fargate, inside the running app,
# with the live code, settings and database.
#   cloud/aws/fargate/manage.sh aws-fargate-stg createsuperuser    # the first admin
#   cloud/aws/fargate/manage.sh aws-fargate-stg showmigrations     # which migrations have run
#   cloud/aws/fargate/manage.sh aws-fargate-stg shell              # Python: type or paste code
# Needs aws, signed in, Terraform, and a first deploy. Also needs AWS's Session Manager
# plugin, installed once (on a Mac: brew install --cask session-manager-plugin).
#
# The command runs on AWS, so the secrets never leave it, and it can ask you questions.
# It shares the app's memory, so avoid heavy commands during an emergency. AWS closes a
# session after 20 minutes with nothing typed or shown.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/aws/fargate/_common.sh
. cloud/aws/fargate/_common.sh
[ "$#" -ge 2 ] || fail "Usage: cloud/aws/fargate/manage.sh <install> <command>, such as: cloud/aws/fargate/manage.sh aws-fargate-stg showmigrations"
install="$1"
load_settings "$install"
[ "$RUNNING" != false ] || fail "$install is paused. Start it first: cloud/aws/fargate/start.sh $install"
shift

cat <<END
EOCAlert command for $install ($MODE), as $account:

  python manage.py $*

It runs on AWS, inside the running app, against the live database.

END
confirm

# aws ecs list-tasks: find a running copy of the app.
#   --cluster, --service-name   the app
#   --query, --output text      only the first copy's ID
#   "$p" "$r"                   the account and region
task="$(aws ecs list-tasks --cluster eocalert --service-name eocalert \
  --query 'taskArns[0]' --output text "$p" "$r")"
[ "$task" != None ] || fail "The app isn't running. Deploy first: cloud/aws/fargate/deploy.sh $install"

# printf %q: keep a part with spaces in one piece.
command="python /app/manage.py$(printf ' %q' "$@")"

# aws ecs execute-command: run it in that copy, connected to this terminal.
#   --cluster, --task   the copy
#   --interactive       what you type goes to the command
#   --command           the command
#   "$p" "$r"           the account and region
run aws ecs execute-command --cluster eocalert --task "$task" --interactive --command "$command" "$p" "$r"
