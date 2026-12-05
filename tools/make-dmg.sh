#!/bin/sh
#
# Builds the release disk image: archives the TiMac scheme, exports it signed with
# Developer ID (tools/ExportOptions.plist), and packs TiMac.app, an Applications link,
# README.md and LICENSE.md into build/release/TiMac-<version>.dmg, signed with the same identity.
#
# Run tools/build-tipi-runtime.sh first, or the app ships without the built-in TIPI.
# With NOTARY_PROFILE set to a notarytool keychain profile
# (xcrun notarytool store-credentials <name>), the image is notarized and stapled.
#
# Usage: tools/make-dmg.sh

set -e

REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT="$REPO/build/release"
cd "$REPO"

[ -d build/tipi-runtime ] || echo "warning: build/tipi-runtime is missing; the app will have no built-in TIPI" >&2

rm -rf "$OUT/TiMac.xcarchive" "$OUT/export" "$OUT/dmgroot"
mkdir -p "$OUT"
xcodebuild -project TiMac.xcodeproj -scheme TiMac -configuration Release \
    -archivePath "$OUT/TiMac.xcarchive" archive -allowProvisioningUpdates > "$OUT/archive.log" 2>&1 \
    || { tail -20 "$OUT/archive.log"; exit 1; }
xcodebuild -exportArchive -archivePath "$OUT/TiMac.xcarchive" -exportPath "$OUT/export" \
    -exportOptionsPlist tools/ExportOptions.plist -allowProvisioningUpdates > "$OUT/export.log" 2>&1 \
    || { tail -20 "$OUT/export.log"; exit 1; }

APP="$OUT/export/TiMac.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT/TiMac-$VERSION.dmg"

mkdir "$OUT/dmgroot"
ditto "$APP" "$OUT/dmgroot/TiMac.app"
ln -s /Applications "$OUT/dmgroot/Applications"
cp README.md LICENSE.md "$OUT/dmgroot/"

rm -f "$DMG"
hdiutil create -volname "TiMac $VERSION" -srcfolder "$OUT/dmgroot" -format UDZO -ov "$DMG"

# Sign the image with the certificate that signed the app, so Gatekeeper accepts the DMG itself.
# By its SHA-1, since a renewed Developer ID certificate has the same name as the old one.
codesign -dvv "$APP" 2>&1 | grep -q "^Authority=Developer ID Application: " \
    || { echo "the exported app isn't signed with Developer ID" >&2; exit 1; }
CERTS=$(mktemp -d)
(cd "$CERTS" && codesign -d --extract-certificates "$APP" 2>/dev/null)
IDENTITY=$(openssl x509 -inform DER -in "$CERTS/codesign0" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
rm -rf "$CERTS"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [ -n "$NOTARY_PROFILE" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
else
    echo "NOTARY_PROFILE not set: $DMG is signed but not notarized" >&2
fi
echo "$DMG"
