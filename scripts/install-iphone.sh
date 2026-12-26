#!/bin/bash
# Builds Atrium as the owner runs it (Release) and installs it on their iPhone. `make iphone` generates the
# project first. It needs the owner's team in Config/Private.xcconfig (see Private.xcconfig.example), and one
# iPhone that's paired with this Mac in Xcode and has Developer Mode on. The app keeps its data.
#
# The first time, Xcode registers the iPhone and Atrium's identifier in the owner's Apple Developer account.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

DEVICES=$(mktemp "${TMPDIR:-/tmp}/atrium-devices.XXXXXX")
trap 'rm -f "$DEVICES"' EXIT
xcrun devicectl list devices --quiet --json-output "$DEVICES" \
  --filter "hardwareProperties.reality == 'physical' AND hardwareProperties.deviceType == 'iPhone'" >/dev/null
COUNT=$(plutil -extract result.devices raw -o - "$DEVICES")
if [ "$COUNT" != 1 ]; then
  echo "Found $COUNT iPhones paired with this Mac, and this needs exactly one. Pair it in Xcode (Window > Devices and Simulators)." >&2
  exit 1
fi
UDID=$(plutil -extract result.devices.0.hardwareProperties.udid raw -o - "$DEVICES")

xcodebuild -quiet -skipMacroValidation -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  -project Atrium.xcodeproj -scheme Atrium -configuration Release -derivedDataPath build/DerivedData \
  -destination "platform=iOS,id=$UDID" build
xcrun devicectl device install app --quiet --device "$UDID" build/DerivedData/Build/Products/Release-iphoneos/Atrium.app
echo "Installed Atrium on the iPhone."
