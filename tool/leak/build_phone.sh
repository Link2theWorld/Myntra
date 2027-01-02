#!/usr/bin/env bash
# Builds the phone app with the rig's commands in it for an x86_64 emulator.
#   build_phone.sh <checkout to build> <folder for the APK> <release tag>
set -euo pipefail

checkout="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
tag="$3"
python3 "$(dirname "$0")/hooks.py" "$checkout"
cd "$checkout"
flutter pub get
python3 - "$tag" <<'PY'
import json
import pathlib
import sys

defines = {'APP_ENV': 'stable', 'RELEASE_TAG': sys.argv[1], 'LEAK_RIG': 'true', 'LEAK_RIG_PORT': '17899'}
pin = pathlib.Path('tool/mintyx_pin.json')
if pin.exists():
    pinned = json.loads(pin.read_text())
    defines.update({
        'MINTYX_RELEASE_TAG': pinned['tag'], 'MINTYX_LINUX_AMD64_SHA256': pinned['linux_amd64_sha256'],
        'MINTYX_LINUX_ARM64_SHA256': pinned['linux_arm64_sha256']})
pathlib.Path('env.json').write_text(json.dumps(defines))
PY
version="${tag##*-v}"
flutter build apk --release --split-per-abi --target-platform android-x64 \
  --target=tool/leak/main_phone.dart --dart-define-from-file=env.json \
  --build-name "$version" --build-number 1
cp build/app/outputs/flutter-apk/app-x86_64-release.apk "$out/app.apk"
