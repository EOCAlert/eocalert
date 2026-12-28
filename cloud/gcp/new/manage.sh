#!/usr/bin/env bash
# Run a Django management command on one install on Google Cloud, in the job
# eocalert-manage, with the live code, settings and database.
# (In new/ only until every install uses Terraform: it then replaces cloud/gcp/manage.sh.)
#   cloud/gcp/new/manage.sh gcp-stg createsuperuser             # the first admin
#   cloud/gcp/new/manage.sh gcp-stg showmigrations              # which migrations have run
#   cloud/gcp/new/manage.sh gcp-stg shell -c "$(cat fix.py)"    # a Python script
# Needs gcloud and Terraform, both signed in, and a first deploy. The command runs on
# Google's servers, so the secrets never leave Google, and its output shows when it ends.
#
# A job can't answer questions, so shell needs -c, and dbshell and changepassword
# can't run. createsuperuser asks here instead, then passes the answers on.
# A command is stopped after 10 minutes, the job's limit.
# It uses the last deployed version: after a rollback, deploy again first.
# Don't run it during a deploy: the deploy changes the same job.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/../../.."

# shellcheck source=cloud/gcp/new/_common.sh
. cloud/gcp/new/_common.sh
[ "$#" -ge 2 ] || fail "Usage: cloud/gcp/new/manage.sh <install> <command>, such as: cloud/gcp/new/manage.sh gcp-stg showmigrations"
load_settings "$1"
shift

case "$1" in
  dbshell) fail "dbshell needs someone typing, which a job can't do: use the SQL editor in the Neon or Cloud SQL console." ;;
  changepassword) fail "changepassword needs someone typing, which a job can't do: change it in the admin screens." ;;
  shell) [[ " $* " == *" -c "* ]] || fail "shell needs someone typing, which a job can't do: pass the code with -c." ;;
esac

job=eocalert-manage

cat <<EOF
EOCAlert command for $PROJECT_ID ($MODE), as $account:

  python manage.py $*

It runs on Google Cloud, in the $job job, with the last deployed version,
against the live database ($DATABASE).

EOF
confirm

# The command, for gcloud: its parts joined with ;; instead of commas (^;;^ says
# so), so a part may contain commas, as Python code often does.
args="^;;^manage.py"
for arg in "$@"; do args="$args;;$arg"; done
env_flag=""

# createsuperuser: ask here, then pass the email and name as settings, and the
# password through a secret that lasts only for this run.
if [ "$1" = createsuperuser ]; then
  read -rp "Email: " email
  read -rp "Name: " name
  IFS= read -rsp "Password (at least 12 characters): " password
  echo
  IFS= read -rsp "The password again: " again
  echo
  [ "$password" = "$again" ] || fail "The passwords didn't match."

  # With --noinput, createsuperuser skips Django's password rules (such as
  # refusing common passwords), so only the length is checked, here.
  [ "${#password}" -ge 12 ] || fail "The password must be at least 12 characters."

  # With --noinput, Django reads the answers from these settings.
  args="$args;;--noinput"
  env_flag="--update-env-vars=^;;^DJANGO_SUPERUSER_EMAIL=$email;;DJANGO_SUPERUSER_NAME=$name"

  # Afterwards, however the script ends: take the secret off the job, then delete it.
  #   --remove-secrets   take this setting off the job
  #   --quiet            don't ask to confirm the delete
  cleanup() {
    run gcloud run jobs update "$job" --remove-secrets=DJANGO_SUPERUSER_PASSWORD "$r" "$p" || true
    run gcloud secrets delete first-admin-password --quiet "$p" || true
  }

  # trap: run cleanup however the script ends, even after Ctrl-C.
  trap cleanup EXIT

  # gcloud secrets create <name>: a new secret, with what's piped in as its value.
  #   --data-file=-                       read the value from the pipe, never the command line
  #   --replication-policy=user-managed   keep it only in the locations below
  #   --locations                         the region
  #   "$p"                                the project
  printf %s "$password" | run gcloud secrets create first-admin-password --data-file=- \
    --replication-policy=user-managed --locations="$REGION" "$p"

  # gcloud secrets add-iam-policy-binding <secret>: let eocalert-run read only this secret.
  #   --member        the account the job runs as
  #   --role          read the secret's value
  #   --format=none   print nothing when it works
  #   "$p"            the project
  run gcloud secrets add-iam-policy-binding first-admin-password --member="serviceAccount:$RUNNER" \
    --role=roles/secretmanager.secretAccessor --format=none "$p"

  # gcloud run jobs update <job>: give the job the password, as the setting Django reads.
  #   --update-secrets   the setting, from the secret's first version
  #   "$r" "$p"          the region and project
  run gcloud run jobs update "$job" --update-secrets=DJANGO_SUPERUSER_PASSWORD=first-admin-password:1 "$r" "$p"
fi

start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# gcloud run jobs execute <job>: run the command now, instead of the migrations.
#   --args              the command, for this run only
#   $env_flag           with createsuperuser: the email and name, for this run only
#   --wait              until it ends, and fail if the command fails
#   "$r" "$p"           the region and project
status=0
run gcloud run jobs execute "$job" --args="$args" ${env_flag:+"$env_flag"} --wait "$r" "$p" || status=$?

# Cloud Logging takes a few seconds to receive the command's last lines.
sleep 10

step "What the command printed"
# gcloud logging read <filter>: the job's output since the run started.
#   --order=asc   oldest first, as it was printed
#   --format      only the text
#   "$p"          the project
gcloud logging read "resource.type=cloud_run_job AND resource.labels.job_name=$job AND timestamp>=\"$start\" AND (log_id(\"run.googleapis.com/stdout\") OR log_id(\"run.googleapis.com/stderr\"))" \
  --order=asc --format='value(textPayload)' "$p"

[ "$status" -eq 0 ] || fail "The command failed: see what it printed above."
