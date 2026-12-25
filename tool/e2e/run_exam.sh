#!/bin/bash
# Sits this machine's part of the exam, first the service and then the whole
# app: run_exam.sh <Myntra Concord Dev.app> <folder for the log and the rows>
set -uo pipefail

app=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
programs="$app/Contents/MacOS"
mkdir -p "$out"
export CONCORD_E2E_LOG="$out/log.txt"
# Nobody is here to agree to the terms. The package's exam asks about those.
export FLCLASH_ACCEPT_DISCLAIMER=1

# The runner's own agent sits behind the same block, so whatever hangs, the
# network opens again.
nohup sh -c "sleep ${CONCORD_E2E_LIMIT:-900}; sh '$here/open_network.sh'" > /dev/null 2>&1 &
trap 'sh "$here/open_network.sh"' EXIT

codesign --verify --strict --deep "$app" || exit 1
sudo "$programs/MyntraConcordHelper" install --owner-uid "$(id -u)" || exit 1

sit() {
  export CONCORD_E2E_LAYER=$1 CONCORD_E2E_ROWS="$out/rows-$1.jsonl"
  rm -f "$CONCORD_E2E_ROWS"
  "$programs/Myntra Concord Dev"
}

status=0
for layer in core app; do
  sit $layer
  code=$?
  # The examiner was blind, which says nothing about the app.
  if [ $code = 3 ]; then
    sit $layer
    code=$?
  fi
  [ $code = 0 ] || status=$code
done
exit $status
