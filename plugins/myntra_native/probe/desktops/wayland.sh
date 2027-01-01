#!/usr/bin/env bash
# wayland.sh gnome|kde <command>: runs it on a GNOME or KDE desktop without a screen.
# In a container, start that with systemd and call this as a user who lingers: GNOME
# does not come up without logind.
set -euo pipefail

desktop=$1
shift
logs=${DESKTOP_LOGS:-$(mktemp -d)}
mkdir -p "$logs"

packages=(
  dbus dbus-user-session libgl1-mesa-dri libglib2.0-bin python3-gi
  xdg-desktop-portal xwayland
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

owned() {
  for _ in $(seq 100); do
    if gdbus call --session -d org.freedesktop.DBus -o /org/freedesktop/DBus \
      -m org.freedesktop.DBus.NameHasOwner "$1" 2>/dev/null | grep -q true; then
      return
    fi
    sleep 0.2
  done
  echo "$1 never came" >&2
  tail -20 "$logs"/*.log >&2
  exit 1
}

inside() {
  export XDG_SESSION_TYPE=wayland LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=wayland
  export WAYLAND_DISPLAY=myntra-0
  case $desktop in
    gnome)
      export XDG_CURRENT_DESKTOP=GNOME
      gsettings set org.gnome.shell disable-user-extensions false
      gsettings set org.gnome.shell enabled-extensions \
        "['$(basename /usr/share/gnome-shell/extensions/*ppindicator*)']"
      start shell env -u WAYLAND_DISPLAY gnome-shell --headless --wayland \
        --wayland-display "$WAYLAND_DISPLAY" --virtual-monitor 1280x800 --unsafe-mode
      owned org.gnome.Shell
      # It starts in the overview, where no window has the keyboard.
      gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell \
        -m org.gnome.Shell.Eval 'Main.overview.hide()' > /dev/null
      ;;
    kde)
      export XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6
      export QT_QPA_PLATFORM=wayland
      start shell env -u WAYLAND_DISPLAY kwin_wayland --virtual --width 1280 \
        --height 800 --no-lockscreen --socket "$WAYLAND_DISPLAY" --xwayland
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

export desktop logs
export -f inside owned start
exec dbus-run-session -- bash -euo pipefail -c 'inside "$@"' "$desktop" "$@"
