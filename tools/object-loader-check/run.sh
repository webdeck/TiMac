#!/bin/sh
# Checks ObjectLoader (option 3 linking, option 5 chains) without the app. See docs/object-files.md.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
# The files the Quick Look extension compiles too (see "Rules that apply everywhere" in CLAUDE.md)
shared=$(ls TiMac/Emulator/HFDC/*.swift | grep -vE '/(CorCompDiskController|HDC9234|MFMHardDisk|MM58274C|MyarcDiskController|MyarcHFDC|TIDiskController|WDFDC)\.swift$')
swiftc -O -enable-bare-slash-regex -o "$out/check" TiMac/Emulator/TMS9900Disassembler.swift TiMac/Emulator/BasicTokenizer.swift \
    TiMac/Emulator/ObjectLoader.swift TiMac/Emulator/AssemblySymbols.swift TiMac/Emulator/GPLDisassembler.swift $shared tools/object-loader-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log"; exit 1; }
"$out/check" "$@"
