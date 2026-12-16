#!/bin/sh
# Checks PCodeDisassembler and PSystemVolume without the app. Arguments: p-System disk images
# (90K sector dumps), and optionally the card's GROMs as one 64K .bin file.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
# The files the Quick Look extension compiles too (see "Rules that apply everywhere" in CLAUDE.md)
shared=$(ls TiMac/Emulator/HFDC/*.swift | grep -vE '/(CorCompDiskController|HDC9234|MFMHardDisk|MM58274C|MyarcDiskController|MyarcHFDC|TIDiskController|WDFDC)\.swift$')
swiftc -O -o "$out/check" TiMac/Emulator/TMS9900Disassembler.swift $shared tools/pcode-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log"; exit 1; }
"$out/check" "$@"
