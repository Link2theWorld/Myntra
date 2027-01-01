#!/bin/bash
# does anything else get a turn while something moves all the time?
run() {
  name=$1; shift
  echo "[spin] $name"
  (sleep 14; echo quit) | env SPIN=1 "$@" "$STAGE_APP" > out/spin-$name.out 2> out/spin-$name.err &
  sleep 7
  pid=$(pgrep -f "$STAGE_APP" | tail -1)
  sudo eu-stack -p "$pid" > out/spin-$name.stack 2>&1
  ps -L -o tid,comm,pcpu -p "$pid" | sort -k3 -rn | head -4
  sleep 8; kill "$pid" 2>/dev/null
  cat out/spin-$name.out; tail -3 out/spin-$name.err
}
run wayland A=1
run hardware -u LIBGL_ALWAYS_SOFTWARE
run software FLUTTER_LINUX_RENDERER=software
run xwayland GDK_BACKEND=x11 DISPLAY=$(ls /tmp/.X11-unix | sed 's/X/:/' | grep -v ":${DESKTOP_X11#:}$" | tail -1)
