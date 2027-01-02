#!/usr/bin/env bash
# Runs a command on the desktop there is, and on Linux on an X11 screen made for it.
set -euo pipefail

# Windows 11 has the start menu back by the time the stage is built, and the first
# press goes to that.
if [[ "${RUNNER_OS:-} ${RUNNER_ARCH:-}" = 'Windows ARM64' ]]; then
  taskkill //F //IM SearchHost.exe //IM StartMenuExperienceHost.exe > /dev/null 2>&1 || true
  sleep 3
fi

if [[ "$(uname)" != Linux || -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
  exec "$@"
fi

export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
exec dbus-run-session -- xvfb-run --auto-servernum \
  --server-args='-screen 0 1280x800x24' bash -c 'openbox & exec "$@"' desktop "$@"
