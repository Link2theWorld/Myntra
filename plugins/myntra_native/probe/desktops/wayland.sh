#!/usr/bin/env bash
# wayland.sh gnome|kde <command>: runs it on a GNOME or KDE desktop without a screen.
# In a container, start that with systemd and call this as a user who lingers: GNOME
# does not come up without logind. KDE is a window of an X11 screen, `DESKTOP_X11`,
# where `xdotool` is the mouse and `import` takes the pictures.
set -euo pipefail

desktop=$1
shift
logs=${DESKTOP_LOGS:-$(mktemp -d)}
mkdir -p "$logs"

packages=(
  dbus dbus-user-session imagemagick libgl1-mesa-dri libglib2.0-bin python3-gi
  xdg-desktop-portal xdotool xvfb xwayland
)
case $desktop in
  gnome)
    packages+=(
      gnome-settings-daemon gnome-shell gnome-shell-extension-appindicator
      gsettings-desktop-schemas xdg-desktop-portal-gnome
    )
    ;;
  kde)
    packages+=(
      kde-cli-tools kglobalacceld kio6 kwin-wayland libkf6config-bin plasma-desktop
      plasma-workspace qml6-module-org-kde-breeze xdg-desktop-portal-kde
    )
    ;;
esac
as_root=()
if [[ $(id -u) != 0 ]]; then as_root=(sudo); fi
if [[ -z ${DESKTOP_INSTALLED:-} ]]; then
  "${as_root[@]}" apt-get update -qq
  "${as_root[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    --no-install-recommends "${packages[@]}" > "$logs/packages.log" 2>&1 ||
    { tail -20 "$logs/packages.log" >&2; exit 1; }
fi

start() {
  local name=$1
  shift
  "$@" > "$logs/$name.log" 2>&1 &
}

eventually() {
  local what=$1
  shift
  for _ in $(seq 100); do
    if "$@" > /dev/null 2>&1; then return; fi
    sleep 0.2
  done
  echo "$what never came" >&2
  tail -20 "$logs"/*.log >&2
  exit 1
}

is_owned() {
  gdbus call --session -d org.freedesktop.DBus -o /org/freedesktop/DBus \
    -m org.freedesktop.DBus.NameHasOwner "$1" | grep -q true
}

owned() { eventually "$1" is_owned "$1"; }

in_shell() {
  gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell \
    -m org.gnome.Shell.Eval "$1" | grep -q '^(true'
}

inside() {
  export XDG_SESSION_TYPE=wayland LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=wayland
  export WAYLAND_DISPLAY=myntra-0
  case $desktop in
    gnome)
      export XDG_CURRENT_DESKTOP=GNOME
      gsettings set org.gnome.shell disable-user-extensions false
      # A mouse that is made here starts in the corner that opens the overview.
      gsettings set org.gnome.desktop.interface enable-hot-corners false
      gsettings set org.gnome.shell enabled-extensions \
        "['$(basename /usr/share/gnome-shell/extensions/*ppindicator*)']"
      start shell env -u WAYLAND_DISPLAY gnome-shell --headless --wayland \
        --wayland-display "$WAYLAND_DISPLAY" --virtual-monitor 1280x800 --unsafe-mode
      # Once it is up it opens the overview, where no window gets the mouse.
      eventually 'GNOME Shell' in_shell \
        'if (Main.layoutManager._startingUp) throw 0; Main.overview.hide()'
      eventually 'the way out of the overview' in_shell \
        'if (Main.overview.visible) throw 0'
      ;;
    kde)
      export XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6
      start x11 Xvfb "$DESKTOP_X11" -screen 0 1280x800x24
      eventually "$DESKTOP_X11" test -S "/tmp/.X11-unix/X${DESKTOP_X11#:}"
      export QT_QPA_PLATFORM=wayland
      start shell env -u WAYLAND_DISPLAY kwin_wayland --x11-display "$DESKTOP_X11" \
        --width 1280 --height 800 --no-lockscreen --socket "$WAYLAND_DISPLAY" --xwayland
      owned org.kde.KWin
      start kded kded6
      start plasma plasmashell
      ;;
  esac
  dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP \
    XDG_SESSION_TYPE 2>/dev/null
  owned org.kde.StatusNotifierWatcher
  if [[ $desktop = kde ]]; then
    start portal-kde "$(ls /usr/lib/*/libexec/xdg-desktop-portal-kde)"
    owned org.freedesktop.impl.portal.desktop.kde
  fi
  start portal /usr/libexec/xdg-desktop-portal
  owned org.freedesktop.portal.Desktop
  sleep 2
  local code=0
  "$@" || code=$?
  jobs -p | xargs -r kill 2>/dev/null || true
  exit "$code"
}

export desktop logs DESKTOP_X11=${DESKTOP_X11:-:87}
export -f eventually in_shell inside is_owned owned start
exec dbus-run-session -- bash -euo pipefail -c 'inside "$@"' "$desktop" "$@"
