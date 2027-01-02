#!/usr/bin/env bash
# linux_setup.sh <out>...: what the bench needs on a runner, and each build of
# build_linux.sh owned by root, as its Helper asks.
set -euo pipefail
sudo apt-get update
sudo apt-get install -y xvfb openbox xdotool wmctrl strace nftables dbus-daemon gnome-keyring \
  python3-gi gir1.2-glib-2.0 fonts-noto-cjk fonts-noto-color-emoji libgtk-3-0t64 libsecret-1-0 \
  pkexec systemd-resolved
for folder in "$@"; do sudo chown -R root:root "$folder"; done
python3 --version
nproc
grep -m1 'model name' /proc/cpuinfo
