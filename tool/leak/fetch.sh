#!/usr/bin/env bash
# Takes what an earlier job or run built: fetch.sh <artifact> <folder>
set -euo pipefail

id="$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$1" --jq '[.artifacts[] | select(.expired | not)][0].id')"
mkdir -p "$2"
gh api "repos/$GITHUB_REPOSITORY/actions/artifacts/$id/zip" > fetched.zip
"$(command -v python3 || command -v python)" -m zipfile -e fetched.zip "$2"
rm fetched.zip
if [ -f "$2/app.tar.gz" ]; then
  tar -xzf "$2/app.tar.gz" -C "$2"
  rm "$2/app.tar.gz"
fi
