#!/bin/bash
# the screen is X11, or a KWin in a window of it
say() { echo "[bar] $*"; }
mkdir -p out
rm -f /tmp/orders; mkfifo /tmp/orders
"$STAGE_APP" < /tmp/orders > out/app-$1.out 2> out/app-$1.err &
pid=$!
exec 7> /tmp/orders
sleep 6
geo() {
  if [ "$1" = x11 ]; then w=$(xdotool search --onlyvisible --name 'Myntra Stage' | tail -1); eval "$(xdotool getwindowgeometry --shell "$w")"; echo "$X $Y $WIDTH $HEIGHT"
  else
    cat > /tmp/geo.js <<'J'
for (const w of workspace.windowList()) if (w.caption.includes('Myntra')) { const g = w.frameGeometry; callDBus('org.freedesktop.Notifications', '/none', 'none.none', `GEO ${Math.round(g.x)} ${Math.round(g.y)} ${Math.round(g.width)} ${Math.round(g.height)}`); print(`GEO ${Math.round(g.x)} ${Math.round(g.y)} ${Math.round(g.width)} ${Math.round(g.height)}`); }
J
    n=$(gdbus call --session -d org.kde.KWin -o /Scripting -m org.kde.kwin.Scripting.loadScript /tmp/geo.js "g$RANDOM" | grep -oE '[0-9]+' | tail -1)
    gdbus call --session -d org.kde.KWin -o "/Scripting/Script$n" -m org.kde.kwin.Script.run >/dev/null; sleep .4
    grep -aoE 'GEO .*' ${DESKTOP_LOGS:-out}/shell.log | tail -1 | cut -d' ' -f2-
  fi
}
k=$1
a=($(geo $k)); say "$k rect ${a[*]}"
xdotool mousemove $((a[0]+400)) $((a[1]+20)); sleep .3; xdotool mousedown 1; sleep .1
for i in $(seq 10); do xdotool mousemove_relative -- 10 8; sleep .03; done; xdotool mouseup 1; sleep .6
b=($(geo $k)); say "$k drag moved by $((b[0]-a[0])),$((b[1]-a[1]))"
xdotool mousemove $((b[0]+150)) $((b[1]+20)) sleep .3 click 1; sleep .5; say "$k clicked hole"
xdotool mousemove $((b[0]+400)) $((b[1]+20)) sleep .8 click 1; sleep .1; xdotool click 1; sleep 1
c=($(geo $k)); say "$k double click: ${b[*]:2} to ${c[*]:2}"
xdotool mousemove $((c[0]+400)) $((c[1]+20)) sleep .8 click 1; sleep .1; xdotool click 1; sleep 1
c=($(geo $k)); say "$k and back to ${c[*]:2}"
xdotool mousemove $((c[0]+400)) $((c[1]+200)) sleep .5 click 1; sleep .5; say "$k clicked body"
import -window root out/$k.png
command -v eu-stack >/dev/null && sudo eu-stack -p $pid > out/stack-$k.txt 2>&1
echo quit >&7; sleep 1; kill $pid 2>/dev/null
cat out/app-$1.out; tail -5 out/app-$1.err
