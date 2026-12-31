#!/bin/bash
# Screenshots of Atrium on the iPhone and iPad simulators: dark mode for each time of day, Increase Contrast,
# Reduce Transparency, both ends of the Liquid Glass slider and a large text size. Output goes to
# build/shots/ (gitignored), and `make contrast` measures the text in it.
# `make shots` builds first. The app runs with generic owner details (-AtriumGenericOwner) and made-up
# encryption keys (-AtriumEncryption) or a made-up sync service (-AtriumSync), so the images hold no personal
# data and the script never touches the simulator's keychain or Atrium's database. Still, review every image
# before committing one (CLAUDE.md).
# The simulators' settings are put back as they were when the script ends, even after an error.
#
# Quick mode, for checking one change (spike C6, ADR 0016): `scripts/shots.sh --one NAME [launch args...]`
# shoots just that screen on one simulator (ATRIUM_SHOT_DEVICE, the iPhone by default) at ATRIUM_SHOT_PHASE
# (morning by default). `make shot SHOT=NAME ARGS="..."` builds first.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  echo "usage: scripts/shots.sh [--one NAME [launch args...]]" >&2
  echo "NAME names the image: lowercase letters, digits and hyphens, such as gallery-controls." >&2
  exit 2
}

ONE=""
if [ "${1:-}" = "--one" ]; then
  [ $# -ge 2 ] || usage
  ONE=$2
  shift 2
  # The letters are listed because a range such as a-z can match capitals in some locales.
  case "$ONE" in "" | -* | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) usage ;; esac
elif [ $# -gt 0 ]; then
  usage
fi

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
APP="build/DerivedData/Build/Products/Debug-iphonesimulator/Atrium.app"
OUT="build/shots"
DEVICES="${ATRIUM_SHOT_DEVICES:-iPhone 18 Pro
iPad Pro 13-inch (M5)}"
[ -z "$ONE" ] || DEVICES="${ATRIUM_SHOT_DEVICE:-iPhone 18 Pro}"
PHASES="${ATRIUM_SHOT_PHASES:-morning day evening night}"
ONE_PHASE="${ATRIUM_SHOT_PHASE:-morning}"
WAIT="${ATRIUM_SHOT_WAIT:-3}"

# The app ignores a time of day it doesn't know and follows the clock, so the image would be misnamed.
for phase in $PHASES $ONE_PHASE; do
  case "$phase" in
    morning | day | evening | night) ;;
    *)
      echo "Unknown time of day '$phase': use morning, day, evening or night." >&2
      exit 2
      ;;
  esac
done

[ -d "$APP" ] || { echo "Build the iOS app first: make build-ios" >&2; exit 1; }
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
mkdir -p "$OUT"

# Each line is "<udid> <setting> <value to restore>", "<udid> default <domain> <key> <type> <value or
# absent>", or "<udid> status_bar".
RESTORE=$(mktemp "${TMPDIR:-/tmp}/atrium-shots.XXXXXX")
restore() {
  while read -r udid setting value; do
    if [ "$setting" = status_bar ]; then
      xcrun simctl status_bar "$udid" clear || true
    elif [ "$setting" = default ]; then
      read -r domain key type old <<<"$value"
      if [ "$old" = absent ]; then
        xcrun simctl spawn "$udid" defaults delete "$domain" "$key" 2>/dev/null || true
      else
        xcrun simctl spawn "$udid" defaults write "$domain" "$key" "-$type" "$old" || true
      fi
    else
      xcrun simctl ui "$udid" "$setting" "$value" || true
    fi
  done <"$RESTORE"
  rm -f "$RESTORE"
}
trap restore EXIT

# Changes a simulator UI setting, remembering its first value so `restore` can put it back.
set_ui() { # udid setting value
  if ! grep -q "^$1 $2 " "$RESTORE"; then
    echo "$1 $2 $(xcrun simctl ui "$1" "$2")" >>"$RESTORE"
  fi
  xcrun simctl ui "$1" "$2" "$3"
}

# Changes a simulator setting that simctl has no command for, by its default, remembering its first value
# so `restore` can put it back. Apps read it when they launch.
set_default() { # udid domain key type value
  if ! grep -q "^$1 default $2 $3 " "$RESTORE"; then
    echo "$1 default $2 $3 $4 $(xcrun simctl spawn "$1" defaults read "$2" "$3" 2>/dev/null || echo absent)" >>"$RESTORE"
  fi
  xcrun simctl spawn "$1" defaults write "$2" "$3" "-$4" "$5"
}

# Reduce Transparency, as the Settings app sets it.
reduce_transparency() { set_default "$1" com.apple.Accessibility EnhancedBackgroundContrastEnabled bool "$2"; }
# The Liquid Glass slider: 0 is Clear, 0.5 (the default) the middle, and 1 Tinted.
glass_tint() { set_default "$1" com.apple.UIKit UIViewGlassTintAmount float "$2"; }

# The newest iOS simulator with this exact name.
udid_for() {
  xcrun simctl list devices available -j | python3 -I -c '
import json, sys
name, best = sys.argv[1], None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime:
        continue
    parts = []
    for part in runtime.rsplit(".iOS-", 1)[1].split("-"):
        if not part.isdigit():
            break
        parts.append(int(part))
    version = tuple(parts)
    for device in devices:
        if device["name"] == name and (best is None or version > best[0]):
            best = (version, device["udid"])
print(best[1] if best else "")
' "$1"
}

slug() { echo "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/-$//'; }

shoot() { # udid name variant phase [launch args...]
  local udid=$1 name=$2 variant=$3 phase=$4
  shift 4
  # Set up, with made-up keys, unless the arguments pick another encryption state. A demo of sync brings its own.
  case " $* " in
    *" -AtriumEncryption "* | *" -AtriumSync "*) ;;
    *) set -- -AtriumEncryption ready "$@" ;;
  esac
  xcrun simctl launch --terminate-running-process "$udid" "$BUNDLE_ID" \
    -AtriumGenericOwner YES -AtriumDayPhase "$phase" "$@" >/dev/null
  sleep "$WAIT"
  xcrun simctl io "$udid" screenshot --type=png "$OUT/$(slug "$name")-$variant-$phase.png" >/dev/null
  echo "  $(slug "$name")-$variant-$phase.png"
}

# A here-string, not a pipe, so the loop runs in this shell: `exit` stops the script, and the devices
# it touches are restored.
while IFS= read -r device; do
  [ -n "$device" ] || continue
  udid=$(udid_for "$device")
  [ -n "$udid" ] || { echo "No simulator named '$device'" >&2; exit 1; }
  echo "$device ($udid)"
  # Booting fails harmlessly when the simulator is already running.
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  set_ui "$udid" appearance dark
  set_ui "$udid" increase_contrast disabled
  set_ui "$udid" content_size large
  reduce_transparency "$udid" NO
  glass_tint "$udid" 0.5
  echo "$udid status_bar" >>"$RESTORE"
  xcrun simctl status_bar "$udid" override --time "09:41" --batteryState charged --batteryLevel 100 \
    --cellularMode active --cellularBars 4 --wifiBars 3 --operatorName "" ||
    echo "  (couldn't set the status bar; carrying on)" >&2
  xcrun simctl install "$udid" "$APP"

  if [ -n "$ONE" ]; then
    shoot "$udid" "$device" "$ONE" "$ONE_PHASE" "$@"
    continue
  fi

  for phase in $PHASES; do shoot "$udid" "$device" dark "$phase"; done
  shoot "$udid" "$device" palette morning -AtriumOpenPalette YES
  shoot "$udid" "$device" gallery morning -AtriumModule gallery
  shoot "$udid" "$device" gallery-controls morning -AtriumLink atrium://gallery/controls
  shoot "$udid" "$device" gallery-samples morning -AtriumLink atrium://gallery/samples
  # Setting up encryption and recovering (ADR 0018), and Today's notice while the key hasn't arrived.
  for state in setup code check waiting recover banner; do
    shoot "$udid" "$device" "encryption-$state" morning -AtriumEncryption "$state"
  done

  # Sync (ADR 0024): signing in (ADR 0025), each state, one device, the kept texts, Today's notices and the row in Settings.
  for state in sign-in set-up ready offline paused refused failed signed-out device kept text today settings; do
    shoot "$udid" "$device" "sync-$state" morning -AtriumSync "$state"
  done

  # The system's setting, not Atrium's launch argument, so the system's glass turns opaque too.
  reduce_transparency "$udid" YES
  shoot "$udid" "$device" reduce-transparency morning
  shoot "$udid" "$device" reduce-transparency-encryption-code morning -AtriumEncryption code
  shoot "$udid" "$device" reduce-transparency-sync-today morning -AtriumSync today
  reduce_transparency "$udid" NO

  # Text on glass is hardest to read at the slider's ends, over the day's bright glow (spike C3).
  for end in clear:0 tinted:1; do
    glass_tint "$udid" "${end#*:}"
    shoot "$udid" "$device" "glass-${end%%:*}" day
    shoot "$udid" "$device" "glass-${end%%:*}-palette" morning -AtriumOpenPalette YES
  done
  glass_tint "$udid" 0.5

  set_ui "$udid" increase_contrast enabled
  shoot "$udid" "$device" increase-contrast morning
  shoot "$udid" "$device" increase-contrast-encryption-check morning -AtriumEncryption check
  shoot "$udid" "$device" increase-contrast-sync-text morning -AtriumSync text
  set_ui "$udid" increase_contrast disabled

  # A large accessibility text size: nothing may run off the screen or break mid-word.
  set_ui "$udid" content_size accessibility-large
  shoot "$udid" "$device" large-text morning
  shoot "$udid" "$device" large-text-controls morning -AtriumLink atrium://gallery/controls
  shoot "$udid" "$device" large-text-encryption-code morning -AtriumEncryption code
  shoot "$udid" "$device" large-text-sync-settings morning -AtriumSync settings
  set_ui "$udid" content_size large
done <<<"$DEVICES"
echo "Saved to $OUT/"
