# The source of a release, with the one plugin its Dart code needs from a submodule.
set -eu
git clone --quiet --depth 1 --branch "$1" https://github.com/Link2theWorld/Myntra.git "$2"
git -C "$2" submodule --quiet update --init --depth 1 plugins/prism_ui
git -C "$2" log -1 --format='%H %D'
