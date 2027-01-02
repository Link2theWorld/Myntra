# The samples of a release, made on this machine: samples.sh <tag> <kinds>
set -eu
case "$(uname -s)" in
  Linux) target=linux ;;
  Darwin) target=macos ;;
  *) target=windows ;;
esac
export SAMPLE_SOURCE="$RUNNER_TEMP/source/$1"
python=$(command -v python3 || command -v python)
"$python" tool/samples/make.py samples --tag "$1" --kinds "$2" \
  --library "$RUNNER_TEMP/library/$1/$target" --out "$RUNNER_TEMP/out"
