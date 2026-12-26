#!/bin/bash
# Sits the release moments against the package a user downloads:
# run_package_exam.sh <dmg or setup.exe> <folder for the log and the rows>
set -uo pipefail

package=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
export CONCORD_E2E_LOG="$out/log.txt" CONCORD_E2E_ROWS="$out/rows-package.jsonl"

open_network() {
  case "$(uname -s)" in
    Darwin) sh "$here/open_network.sh" ;;
    *) pwsh -NoProfile -File "$here/open_network.ps1" ;;
  esac
}

# Away from the app's own pubspec, as the examiner needs none of its packages.
cp -R "$here" "$out/e2e"
dart compile exe "$out/e2e/package_exam.dart" -o "$out/package_exam.exe" || exit 1

(sleep "${CONCORD_E2E_LIMIT:-1200}" && open_network) > /dev/null 2>&1 &
trap open_network EXIT
"$out/package_exam.exe" "$package"
code=$?
rm -rf "$out/e2e" "$out/package_exam.exe"
exit $code
