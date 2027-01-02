# An Android emulator that lets its data be read and keeps an arm64 package
# running: emulator.sh <tag>. Only some images carry a translator, and the older
# ones stop at instructions they do not know, so this takes the first that copes.
set -euo pipefail
package=io.github.link2theworld.myntra
python3 tool/samples/android.py --tag "$1" --only-download "$RUNNER_TEMP/probe"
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

for image in android-36 android-35 android-34 android-32 android-31; do
  image="system-images;$image;google_apis;x86_64"
  "$tools/sdkmanager" --install "$image" > /dev/null || continue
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
      adb install --abi arm64-v8a -g "$RUNNER_TEMP"/probe/*.apk > /dev/null
      adb logcat -c
      adb shell am start -W -n "$package/com.follow.clash.MainActivity"
      sleep 30
      if [ -n "$(adb shell pidof "$package")" ]; then
        echo "$image keeps the app running"
        adb shell settings put global window_animation_scale 0
        exit 0
      fi
      adb logcat -d -v brief libc:F DEBUG:F '*:S' | head -40
      ;;
  esac
  adb emu kill || true
  sleep 10
done
echo 'no image translates arm64' >&2
exit 1
