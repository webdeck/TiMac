#!/bin/sh
# Builds "TiMac Test" (bundle ID com.webdeck.TiMac.Test) into build/test.
# Its own bundle ID gives it its own sandbox container, so settings, granted
# folders and saved files changed while testing never touch the normal app's.
# Only this Mac's architecture is built, which halves the time.
# Sparkle's automatic update checks are off. Prints the app's path.
set -e
cd "$(dirname "$0")/.."
python3 tools/setup-summary-check/names.py >&2     # favorites' descriptions know every console, card and drive
xcodebuild -project TiMac.xcodeproj -scheme TiMac -configuration Release \
    -derivedDataPath build/test -allowProvisioningUpdates -quiet \
    TIMAC_ID_SUFFIX=.Test TIMAC_NAME_SUFFIX=" Test" TIMAC_UPDATE_CHECKS=NO ARCHS="$(uname -m)" build >&2
echo "$PWD/build/test/Build/Products/Release/TiMac.app"
