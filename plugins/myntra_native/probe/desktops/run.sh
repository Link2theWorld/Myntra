#!/usr/bin/env bash
# Runs a command on the desktop there is, and on Linux on an X11 screen made for it.
set -euo pipefail

if [[ "$(uname)" != Linux || -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
  exec "$@"
fi

export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
exec dbus-run-session -- xvfb-run --auto-servernum \
  --server-args='-screen 0 1280x800x24' bash -c 'openbox & exec "$@"' desktop "$@"
