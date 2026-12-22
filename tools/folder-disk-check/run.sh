#!/bin/sh
# Checks folder disks (FolderSync, FolderDiskFiles, BasicTokenizer) without the app, in a temporary
# folder, against tools/tipi-to-chd.py. See docs/folder-disks.md.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'chflags -R nouchg "$out"; rm -rf "$out"' EXIT
# The files the Quick Look extension compiles too (see "Rules that apply everywhere" in CLAUDE.md)
shared=$(ls TiMac/Emulator/HFDC/*.swift | grep -vE '/(CorCompDiskController|HDC9234|MFMHardDisk|MM58274C|MyarcDiskController|MyarcHFDC|TIDiskController|WDFDC)\.swift$')
swiftc -O -o "$out/check" TiMac/Emulator/TMS9900Disassembler.swift TiMac/Emulator/BasicTokenizer.swift \
    TiMac/Emulator/FolderDiskFiles.swift TiMac/Emulator/FolderSync.swift $shared tools/folder-disk-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log"; exit 1; }
"$out/check" "$out"
