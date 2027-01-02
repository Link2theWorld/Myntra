#!/usr/bin/env bash
# build_macos.sh <checkout> <ref> <out>: the app of <ref> as its disk image
# holds it, in <out>/ship, and the same app with the bench's hand inside in
# <out>/hand.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$(cd "$1" && pwd)"
ref="$2"
mkdir -p "$3/ship" "$3/hand"
out="$(cd "$3" && pwd)"
name='Myntra Concord.app'

cd "$app"
flutter pub get
if [[ "$ref" == concord-v* ]]; then
  gh release download "$ref" --repo Link2theWorld/Myntra --pattern '*-macos-arm64.dmg' --output "$RUNNER_TEMP/release.dmg"
  hdiutil attach -nobrowse -readonly -mountpoint "$RUNNER_TEMP/dmg" "$RUNNER_TEMP/release.dmg"
  cp -R "$RUNNER_TEMP/dmg/$name" "$out/ship/"
  hdiutil detach "$RUNNER_TEMP/dmg"
  export MYNTRA_CONCORD_EXE="$out/ship/$name/Contents/MacOS/concord"
else
  dart tool/package.dart macos --concord --arch arm64 --tag concord-v0.0.1-pre.1 --env stable
  cp -R "build/macos/Build/Products/Release/$name" "$out/ship/"
  export MYNTRA_CONCORD_EXE="$app/build/mynthe/macos-arm64/mynthe"
fi
export MYNTRA_CONCORD_HELPER="$out/ship/$name/Contents/MacOS/MyntraConcordHelper"
mkdir -p tool/bench/app
cp "$here/app/main_concord.dart" tool/bench/app/
yq -i '.hooks.user_defines.setup.build_assets = false' pubspec.yaml
XCODE_XCCONFIG_FILE="$app/macos/Runner/Configs/Concord.xcconfig" \
  MYNTRA_CONCORD_EXCLUDED_ARCHS=x86_64 FLUTTER_MACOS_ARM64_ONLY=true \
  flutter build macos --release --target=tool/bench/app/main_concord.dart \
  --dart-define=CONCORD_RELEASE=true --dart-define=APP_ENV=stable
cp -R "build/macos/Build/Products/Release/$name" "$out/hand/"
du -sh "$out"/*
codesign -dv "$out/ship/$name" 2>&1 | grep -v Authority | head -5
