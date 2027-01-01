#!/bin/sh
set -eu

target="${FLUTTER_TARGET:-}"
case "${target##*/}" in
  main_concord.dart)
    if [ "${INFOPLIST_FILE:-}" != Runner/ConcordInfo.plist ]; then
      echo 'error: Use a macOS Concord build target' >&2
      exit 1
    fi
    name=mynthe
    other=MyntraCore
    release="$SRCROOT/../build/mynthe/macos-arm64"
    case "$CONFIGURATION" in
      Debug)
        core="$release/$name"
        helper="$SRCROOT/../build/concord-helper/debug/helper"
        ;;
      Release)
        core="${MYNTRA_CONCORD_EXE:?Set the Mynthe release executable}"
        release="$(dirname "$core")"
        helper="${MYNTRA_CONCORD_HELPER:?Set the Concord Helper executable}"
        ;;
      *) exit 1 ;;
    esac
    ;;
  *)
    if [ "${INFOPLIST_FILE:-}" = Runner/ConcordInfo.plist ]; then
      echo 'error: The macOS Concord app requires main_concord.dart' >&2
      exit 1
    fi
    name=MyntraCore
    other=mynthe
    core="$SRCROOT/../libclash/macos/$name"
    ;;
esac

embed() {
  if [ ! -x "$1" ]; then
    echo "error: $1 is missing or not executable" >&2
    exit 1
  fi
  slices="$(lipo -archs "$1")"
  for arch in $ARCHS; do
    case " $slices " in
      *" $arch "*) ;;
      *) echo "error: $1 has no $arch slice (has: $slices)" >&2; exit 1 ;;
    esac
  done
  install -m 755 "$1" "$directory/$2"
  if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$directory/$2"
  fi
}

directory="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH"
rm -f "$directory/$other" "$directory/concord"
embed "$core" "$name"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
geodata="$resources/geodata"
notices="$resources/licenses/mynthe"
rm -rf "$geodata" "$notices"
if [ "$name" = mynthe ]; then
  # The boot guards releases up to 5.2.0 set block only while this is there.
  ln -s "$name" "$directory/concord"
  embed "$helper" MyntraConcordHelper
  mkdir -p "$geodata" "$notices"
  install -m 644 "$SRCROOT/../core/geodata/"cn_*.mrs "$geodata"
  install -m 644 "$release/LICENSE" "$release/THIRD-PARTY-LICENSES.txt" "$notices"
fi
