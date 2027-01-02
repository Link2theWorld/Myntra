# An Android emulator that lets its data be read and runs arm64 packages.
set -euo pipefail
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' |
  sudo tee /etc/udev/rules.d/99-kvm.rules > /dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
export ANDROID_AVD_HOME="$RUNNER_TEMP/avd"
mkdir -p "$ANDROID_AVD_HOME"
tools="$ANDROID_HOME/cmdline-tools/latest/bin"
image='system-images;android-33;google_apis;x86_64'
yes | "$tools/sdkmanager" --licenses > /dev/null || true
"$tools/sdkmanager" --install platform-tools emulator "$image" > /dev/null
echo no | "$tools/avdmanager" create avd --force --name sample --package "$image" --device pixel_5
echo "$ANDROID_HOME/platform-tools" >> "$GITHUB_PATH"
export PATH="$ANDROID_HOME/platform-tools:$PATH"
nohup "$ANDROID_HOME/emulator/emulator" -avd sample -no-window -no-audio -no-boot-anim \
  -no-snapshot -gpu swiftshader_indirect -memory 4096 > "$RUNNER_TEMP/emulator.log" 2>&1 &
timeout 120 adb wait-for-device || { cat "$RUNNER_TEMP/emulator.log"; exit 1; }
for _ in $(seq 1 100); do
  [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break
  sleep 3
done
adb shell getprop ro.product.cpu.abilist
adb shell settings put global window_animation_scale 0
