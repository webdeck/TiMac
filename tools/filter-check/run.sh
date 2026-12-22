#!/bin/sh
# Checks the display filters without the app. Optional arguments: a PNG to filter, and a folder
# for the results.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -O -o "$out/check" TiMac/Emulator/DisplayFilter.swift TiMac/Emulator/DisplayFilterShaders.swift \
    tools/filter-check/main.swift 2>"$out/log" || { grep error: "$out/log"; exit 1; }
"$out/check" "$@"
