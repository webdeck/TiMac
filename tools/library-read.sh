#!/bin/sh
# Reads the library's manuals into its index without the app, at low priority. Stop it with ^C and run it
# again to go on from the same page. See docs/library.md.
# Usage: tools/library-read.sh [library folder] [minutes]
cd "$(dirname "$0")/.." || exit 1
folder=${1:-library}
[ -f "$folder/Library.sqlite" ] || { echo "$folder has no Library.sqlite: open it in TiMac's Library window first"; exit 1; }
out=$(mktemp -d)
swiftc -O -o "$out/read" TiMac/Models/LibraryRules.swift TiMac/Models/LibraryHardware.swift TiMac/Models/LibraryIndex.swift \
    TiMac/Models/LibraryReader.swift tools/library-read/main.swift 2>"$out/log" || { grep error: "$out/log"; rm -rf "$out"; exit 1; }
exec "$out/read" "$folder" ${2:+"$2"}
