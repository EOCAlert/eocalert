#!/usr/bin/env bash
# Run Terraform for one install, on any cloud.
#   cloud/terraform.sh gcp-stg init     # once: download what it needs
#   cloud/terraform.sh gcp-stg plan     # show what would change, and change nothing
#   cloud/terraform.sh gcp-stg apply    # show it, ask, then make the changes
# Everything after the install's name goes to Terraform. The install's settings are
# in local-terraform/<name>/main.tf: to start, see local-terraform.example/.

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/.."

name="${1:-}"
folder="local-terraform/$name"
if [ -z "$name" ] || [ ! -f "$folder/main.tf" ]; then
  echo "Usage: cloud/terraform.sh <install> <command>: the install is a folder in local-terraform/ with a main.tf" >&2
  exit 1
fi
shift

warn() { printf 'WARNING: %s\n\n' "$*" >&2; }

# git branch --show-current: the branch you're on.
#   -C local-terraform   in your own repo (if you haven't made it one, this is
#                        eocalert's branch again)
branch="$(git branch --show-current)"
[ "$branch" = main ] || warn "RUNNING FROM BRANCH ${branch:-(none)}, NOT MAIN."
branch="$(git -C local-terraform branch --show-current)"
[ "$branch" = main ] || warn "local-terraform/ IS ON BRANCH ${branch:-(none)}, NOT MAIN."

# git status --porcelain: one line per uncommitted change, and nothing if there are none.
#   -C local-terraform   in your own repo, if you made it one
#   .                    only that folder
[ -z "$(git status --porcelain)" ] || warn "THIS FOLDER HAS UNCOMMITTED CHANGES. THEY'LL BE USED."
[ -z "$(git -C local-terraform status --porcelain .)" ] || warn "local-terraform/ HAS UNCOMMITTED CHANGES. THEY'LL BE USED."

# terraform: run the command given after the install's name.
#   -chdir   from the install's folder
terraform -chdir="$folder" "$@"
