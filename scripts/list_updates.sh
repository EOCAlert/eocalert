#!/usr/bin/env bash
# List what can be updated. It only lists; nothing is changed.
#   - Python packages:   direct dependencies with newer versions (uv, on this machine)
#   - Python itself:     .python-version and the Dockerfile's FROM tag vs the newest release
#   - uv:                the Dockerfile's pinned uv vs this machine's uv and the newest release
#   - Tailwind:          the Dockerfile's pinned version vs the newest release
#   - Terraform:         the providers (its plugins): the versions cloud/ allows, the newest,
#                        and what each install in local-terraform/ uses
#   - GitHub Actions:    pinned versions, once .github/workflows/ exists
# Runs on the host (no container needed).

# set: how bash runs this script.
#   -e            stop at the first command that fails (not one tested by if, &&, ||, or !)
#   -u            treat an unset variable as a mistake, and stop
#   -o pipefail   a pipeline fails if any command in it fails
set -euo pipefail
cd "$(dirname "$0")/.."

# --- Python packages ---------------------------------------------------------
echo "=== Python packages (\"latest:\" marks an update) ==="
# uv tree: the packages. --outdated: mark newer versions. --depth 1: direct ones only.
# ( ... ): a subshell, so the setting inside it ends with it.
#   set -x   show the command before running it
(set -x; uv tree --outdated --depth 1)
echo ""

# --- Python itself -------------------------------------------------------------
pinned_python=$(cat .python-version)
from_line=$(grep -m1 '^FROM python:' Dockerfile)
docker_python=$(echo "$from_line" | sed -E 's/^FROM python:([0-9.]+).*/\1/')
minor=$(echo "$pinned_python" | cut -d. -f1,2)
# uv python list <minor>: Python's releases. --only-downloads: ones it can download.
newest_python=$(uv python list "$minor" --only-downloads 2>/dev/null \
  | awk '{print $1}' | grep -E '^cpython-[0-9.]+-' | head -1 | cut -d- -f2)

echo "=== Python ==="
echo ".python-version:   $pinned_python"
echo "Dockerfile:        $from_line"
printf "%-19s%s\n" "Newest $minor:" "${newest_python:-unknown}"
if [ "$pinned_python" != "$docker_python" ]; then
  echo "WARNING: .python-version and the Dockerfile's FROM differ; bump both together."
fi
echo ""

# --- uv ------------------------------------------------------------------------
docker_uv=$(grep -m1 'ghcr.io/astral-sh/uv:' Dockerfile | sed -E 's/.*uv:([0-9.]+).*/\1/')
echo "=== uv ==="
echo "Dockerfile:        $docker_uv"
# uv self version --short: this uv's version only. uv self update --dry-run: the
# newest, without updating.
echo "This machine:      $(uv self version --short)"
uv self update --dry-run 2>&1 | grep -v '^info:' || true
echo ""

# --- Tailwind --------------------------------------------------------------------
docker_tailwind=$(grep -m1 -oE 'tailwindcss/releases/download/v[0-9.]+' Dockerfile | sed 's/.*v//')
# curl: GitHub sends releases/latest on to the newest release, whose address ends in
# its version.
#   -fsSL                   fail on an error page, no progress bar, follow the redirect
#   -o /dev/null            don't keep the page
#   -w '%{url_effective}'   print the address it ended at
newest_tailwind=$(curl -fsSL -o /dev/null -w '%{url_effective}' \
  https://github.com/tailwindlabs/tailwindcss/releases/latest | sed 's/.*\/v//') || newest_tailwind=""
echo "=== Tailwind ==="
echo "Dockerfile:        $docker_tailwind"
echo "Newest:            ${newest_tailwind:-unknown}"
echo ""

# --- Terraform providers -----------------------------------------------------------
echo "=== Terraform providers ==="
# find: every versions.tf file in cloud/.
#   -name versions.tf    only the files with that name
#   -exec awk ... {} +   give them all to awk
# awk: each provider's source and version, one per line.
#   -F'"'   split each line at its quotes, so $2 is what's inside the first pair
# sort: in order.
#   -u      each line only once, since the setups share some providers
find cloud -name versions.tf -exec awk -F'"' '/ source +=/ {name=$2} / version +=/ {print name, $2}' {} + \
  | sort -u | while read -r name allowed; do
  # curl: ask Terraform's public registry about the provider.
  #   -fsSL   fail on an error page, no progress bar, follow redirects
  # grep: find the newest version in the answer.
  #   -o      print only the match
  #   -E      extended patterns, for the +
  newest=$(curl -fsSL "https://registry.terraform.io/v1/providers/$name" \
    | grep -oE '"version":"[0-9.]+"' | head -1 | cut -d'"' -f4) || newest=""
  printf "%-19s%s\n" "${name#*/}:" "allowed $allowed, newest ${newest:-unknown}"
done
# To update an install's: cloud/terraform.sh <install> init -upgrade
for lock in local-terraform/*/.terraform.lock.hcl; do
  [ -f "$lock" ] || continue # no installs here
  # awk: each provider's name and version in the lock file, all on one line. (-F: as above.)
  used=$(awk -F'"' '/^provider/ {name=$2; sub(".*/", "", name)} / version +=/ {printf "%s %s  ", name, $2}' "$lock")
  printf "%-19s%s\n" "$(basename "$(dirname "$lock")"):" "$used"
done
echo ""

# --- GitHub Actions --------------------------------------------------------------
if [ -d .github/workflows ]; then
  echo "=== GitHub Actions (pinned versions; check each action's repo for updates) ==="
  grep -hE 'uses:' .github/workflows/*.y*ml 2>/dev/null \
    | sed -E 's/.*uses:[[:space:]]+//' \
    | sort -u
  echo ""
fi
