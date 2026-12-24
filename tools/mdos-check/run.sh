#!/bin/sh
# Checks MDOSReader and MDOSCall without the app, on a memory image it builds. Optional argument: a dump of a
# Geneve's 2 MB of physical memory with MDOS running, whose tasks, pages and drives it prints.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -O -o "$out/check" TiMac/Emulator/MDOS.swift TiMac/Utilities/UIntExtensions.swift tools/mdos-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log"; exit 1; }
"$out/check" "$@"
