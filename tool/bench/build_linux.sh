#!/usr/bin/env bash
# build_linux.sh <checkout> <ref> <out>: the package of <ref> unpacked into
# <out>/ship, and the same app with the bench's hand inside in <out>/hand.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$(cd "$1" && pwd)"
ref="$2"
mkdir -p "$3"
out="$(cd "$3" && pwd)"

cd "$app"
flutter pub get
if [[ "$ref" == concord-v* ]]; then
  gh release download "$ref" --repo Link2theWorld/Myntra --pattern '*-linux-amd64.deb' --output "$out/release.deb"
else
  dart tool/package.dart linux --concord --arch amd64 --targets deb --tag concord-v0.0.1-pre.1 --env stable
  cp dist/*.deb "$out/release.deb"
fi
dpkg-deb -x "$out/release.deb" "$out/unpacked"
mv "$out/unpacked/usr/libexec/myntra-concord" "$out/ship"
rm -rf "$out/unpacked"

core="$app/build/mynthe/linux-x64/mynthe"
[[ -x "$core" ]] || core="$out/ship/concord"
mkdir -p tool/bench/app
cp "$here/app/main_concord.dart" tool/bench/app/
yq -i '.hooks.user_defines.setup.build_assets = false' pubspec.yaml
for mode in ${MODES:-release debug}; do
  MYNTRA_CONCORD_EXE="$core" MYNTRA_CONCORD_HELPER="$out/ship/MyntraConcordHelper" \
    flutter build linux "--$mode" --no-pub --target=tool/bench/app/main_concord.dart \
    --dart-define=CONCORD_RELEASE=true --dart-define=APP_ENV=stable
  hand="$out/hand"
  [[ "$mode" == release ]] || hand="$out/hand-$mode"
  cp -r "build/linux/x64/$mode/bundle" "$hand"
  mv "$hand/FlClash" "$hand/myntra-concord"
  rm -f "$hand/mynthe" "$hand/concord" "$hand/MyntraConcordHelper"
  for program in mynthe concord MyntraConcordHelper; do
    [[ ! -e "$out/ship/$program" && ! -L "$out/ship/$program" ]] || cp -P "$out/ship/$program" "$hand/"
  done
done
chmod -R u=rwX,go=rX "$out"
du -sh "$out"/*
