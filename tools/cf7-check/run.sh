#!/bin/sh
# Checks the CF7+/nanoPEB volume format (CF7Volume.swift) without the app. See docs/cf7.md.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
shared=$(ls TiMac/Emulator/HFDC/*.swift | grep -vE '/(CorCompDiskController|HDC9234|MFMHardDisk|MM58274C|MyarcDiskController|MyarcHFDC|TIDiskController|WDFDC)\.swift$')
swiftc -Onone -o "$out/check" TiMac/Emulator/TMS9900Disassembler.swift TiMac/Emulator/BasicTokenizer.swift \
    $shared tools/cf7-check/main.swift 2>"$out/log" || { grep error: "$out/log"; exit 1; }
"$out/check" "$out"
