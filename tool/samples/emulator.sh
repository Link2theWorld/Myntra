# An Android emulator that lets its data be read and translates arm64 code. Only
# some images carry the translator, so this takes the first that says it does.
set -euo pipefail
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' |
  sudo tee /etc/udev/rules.d/99-kvm.rules > /dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
export ANDROID_AVD_HOME="$RUNNER_TEMP/avd"
mkdir -p "$ANDROID_AVD_HOME"
tools="$ANDROID_HOME/cmdline-tools/latest/bin"
yes 2> /dev/null | "$tools/sdkmanager" --licenses > /dev/null || true
"$tools/sdkmanager" --install platform-tools emulator > /dev/null
echo "$ANDROID_HOME/platform-tools" >> "$GITHUB_PATH"
export PATH="$ANDROID_HOME/platform-tools:$PATH"

for image in 'android-30;google_apis' 'android-31;google_apis' 'android-34;google_apis' 'android-30;google_apis_playstore'; do
  image="system-images;$image;x86_64"
  "$tools/sdkmanager" --install "$image" > /dev/null
  echo no | "$tools/avdmanager" create avd --force --name sample --package "$image" --device pixel_5 > /dev/null
  nohup "$ANDROID_HOME/emulator/emulator" -avd sample -no-window -no-audio -no-boot-anim \
    -no-snapshot -gpu swiftshader_indirect -memory 4096 > "$RUNNER_TEMP/emulator.log" 2>&1 &
  timeout 120 adb wait-for-device || { cat "$RUNNER_TEMP/emulator.log"; exit 1; }
  for _ in $(seq 1 100); do
    [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break
    sleep 3
  done
  found="$(adb shell getprop ro.product.cpu.abilist)"
  echo "$image: $found"
  case "$found" in
    *arm64-v8a*)
      adb shell settings put global window_animation_scale 0
      exit 0
      ;;
  esac
  adb emu kill || true
  sleep 10
done
echo 'no image translates arm64' >&2
exit 1
