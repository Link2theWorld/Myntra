# The Dart code of a release with the driver on top: library.sh <tag> <target>
set -eu
source="$RUNNER_TEMP/source/$1"
git clone --quiet --depth 1 --branch "$1" https://github.com/Link2theWorld/Myntra.git "$source"
# The one plugin it needs that is a submodule.
git -C "$source" submodule --quiet update --init --depth 1 plugins/prism_ui
python=$(command -v python3 || command -v python)
"$python" tool/samples/make.py library --tag "$1" --target "$2" \
  --source "$source" --out "$RUNNER_TEMP/library/$1/$2"
