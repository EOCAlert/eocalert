#!/usr/bin/env bash
# Send a new version of EOCAlert to one environment on Google Cloud.
#   cloud/gcp/deploy.sh stg     try it on staging first
#   cloud/gcp/deploy.sh prd
# Reads cloud/gcp/<environment>.env. Run setup.sh once before the first deploy.
set -euo pipefail
cd "$(dirname "$0")/../.."

# Not written yet. Planned steps, each naming the project and region:
# 1. Read the settings file, and stop if it's missing.
# 2. Build the image for Google's servers (linux/amd64), even on an Apple Mac.
# 3. Upload it to the environment's Artifact Registry.
# 4. Run the migrations, as a Cloud Run job, before the new version starts.
# 5. Deploy the new version to Cloud Run.
# 6. Print the site's address.
echo "cloud/gcp/deploy.sh isn't written yet: follow the book, Chapter 27, by hand." >&2
exit 1
