# The Android app of a release for an emulator's processor, built the way the
# release was but signed by a key made here: android_source.sh <tag>
set -euo pipefail
source="$RUNNER_TEMP/source/$1"
git -C "$source" submodule --quiet update --init --depth 1 core/Clash.Meta
cd "$source"
version="${1#android-v}"
sed -i "s/^version: .*/version: $version+2026122600/" pubspec.yaml
keytool -genkeypair -keystore android/app/keystore.jks -storepass sample-key \
  -alias myntra -keyalg RSA -validity 3650 -dname CN=sample 2> /dev/null
printf 'storePassword=sample-key\nkeyAlias=myntra\nkeyPassword=sample-key\n' > android/local.properties
flutter pub get > /dev/null
dart tool/package.dart android --arch amd64 --tag "$1" --env stable
ls -l dist
mkdir -p "$RUNNER_TEMP/package"
cp dist/*.apk "$RUNNER_TEMP/package/"
