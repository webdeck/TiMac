#!/bin/sh
# Checks the library's naming, matching, CSV and index rules without the app. See docs/library.md.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -O -o "$out/check" TiMac/Models/LibraryRules.swift TiMac/Models/LibraryHardware.swift TiMac/Models/LibraryIndex.swift tools/library-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log"; exit 1; }
"$out/check" "$out"
