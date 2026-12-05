#!/bin/sh
#
# Adds a release DMG to appcast.xml, the Sparkle feed the app reads (see docs/updates.md).
# Signs the DMG with the EdDSA key in the login keychain (Sparkle's generate_keys).
# Release notes: put TiMac-<version>.md next to the DMG; it's embedded in the feed.
# Then commit appcast.xml and push it, and upload the DMG with the gh command printed at the end.
#
# Usage: tools/publish-update.sh build/release/TiMac-<version>.dmg [--beta]

set -e

DMG=$1
[ -f "$DMG" ] || { echo "usage: $0 <dmg> [--beta]" >&2; exit 1; }
REPO=$(cd "$(dirname "$0")/.." && pwd)
DMG=$(cd "$(dirname "$DMG")" && pwd)/$(basename "$DMG")
VERSION=$(basename "$DMG" .dmg | sed 's/^TiMac-//')

BIN=$(ls -d "$HOME"/Library/Developer/Xcode/DerivedData/TiMac-*/SourcePackages/artifacts/sparkle/Sparkle/bin 2>/dev/null | head -1)
[ -x "$BIN/generate_appcast" ] || { echo "Sparkle's tools not found: build TiMac in Xcode first" >&2; exit 1; }

# generate_appcast reads every archive in its folder, so give it just this one and the current feed
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp "$DMG" "$WORK/"
[ -f "${DMG%.dmg}.md" ] && cp "${DMG%.dmg}.md" "$WORK/"
[ -f "$REPO/appcast.xml" ] && cp "$REPO/appcast.xml" "$WORK/"

CHANNEL=
[ "$2" = "--beta" ] && CHANNEL="--channel beta"
"$BIN/generate_appcast" $CHANNEL --embed-release-notes \
    --download-url-prefix "https://github.com/webdeck/TiMac/releases/download/v$VERSION/" \
    --link https://github.com/webdeck/TiMac -o "$WORK/appcast.xml" "$WORK"
cp "$WORK/appcast.xml" "$REPO/appcast.xml"

PRERELEASE=
[ "$2" = "--beta" ] && PRERELEASE=" --prerelease"
echo "Updated appcast.xml. Next:"
echo "  gh release create v$VERSION \"$DMG\" --title \"TiMac $VERSION\"$PRERELEASE --notes-file <notes>"
echo "  git add appcast.xml && git commit -m \"Release $VERSION\" && git push"
