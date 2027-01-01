#!/usr/bin/env bash
# For the checks that change the proxy or the network, on macOS and Linux.
#   rescue.sh arm <folder>    saves the settings, and puts them back after 10 minutes
#   rescue.sh check <folder>  calls that off, and fails when anything is different now
set -euo pipefail

action=$1
folder=$2
mac_plist=/Library/Preferences/SystemConfiguration/preferences.plist
kde=${XDG_CONFIG_HOME:-$HOME/.config}/kioslaverc

services() { networksetup -listallnetworkservices | tail -n +2 | sed 's/^\*//'; }

look() {
  if [[ $(uname) = Darwin ]]; then
    services | while read -r service; do
      for what in webproxy securewebproxy socksfirewallproxy autoproxyurl proxybypassdomains; do
        echo "$service $what: $(networksetup "-get$what" "$service" | tr '\n' ' ')"
      done
    done
    scutil --proxy
  else
    gsettings list-recursively org.gnome.system.proxy 2>/dev/null | sort || true
    cat "$kde" 2>/dev/null || echo 'no kioslaverc'
    ip route show
    ip -6 route show
  fi
}

restore() {
  if [[ $(uname) = Darwin ]]; then
    # configd keeps what it was told last, so a file put back is not enough.
    services | while read -r service; do
      for what in webproxystate securewebproxystate socksfirewallproxystate autoproxystate; do
        sudo networksetup "-set$what" "$service" off
      done
    done
    sudo cp -p "$folder/preferences.plist" "$mac_plist"
    sudo killall -HUP configd
  else
    # What was never set is not in the dump.
    dconf reset -f /system/proxy/ 2>/dev/null || true
    dconf load /system/proxy/ < "$folder/dconf" 2>/dev/null || true
    if [[ -f "$folder/kioslaverc" ]]; then
      cp -p "$folder/kioslaverc" "$kde"
    else
      rm -f "$kde"
    fi
  fi
}

case $action in
  arm)
    mkdir -p "$folder"
    look > "$folder/before"
    if [[ $(uname) = Darwin ]]; then
      cp -p "$mac_plist" "$folder/preferences.plist"
    else
      dconf dump /system/proxy/ > "$folder/dconf" 2>/dev/null || true
      if [[ -f "$kde" ]]; then cp -p "$kde" "$folder/kioslaverc"; fi
    fi
    nohup bash "$0" later "$folder" > "$folder/later.log" 2>&1 &
    echo $! > "$folder/pid"
    ;;
  later)
    sleep "${RESCUE_AFTER:-600}"
    restore
    echo 'had to put the settings back' | tee "$folder/late"
    ;;
  check)
    kill "$(cat "$folder/pid")" 2>/dev/null || true
    look > "$folder/after"
    diff -u "$folder/before" "$folder/after"
    [[ ! -e "$folder/late" ]]
    ;;
  *)
    exit 2
    ;;
esac
