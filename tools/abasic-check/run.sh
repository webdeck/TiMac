#!/bin/sh
# Builds and runs main.swift against TiMac/Emulator/ABasic.swift and the app's file decoder.
# With a dump of the Geneve's 2 MB of physical memory as an argument, prints what the reader finds in it.
set -e
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$(mktemp -d)
hfdc=$(cd "$root/TiMac/Emulator/HFDC" && ls *.swift | grep -vE '^(CorCompDiskController|HDC9234|MFMHardDisk|MM58274C|MyarcDiskController|MyarcHFDC|TIDiskController|WDFDC)\.swift$' | sed "s,^,$root/TiMac/Emulator/HFDC/,")
printf '%s\n' "$hfdc" | tr '\n' '\0' | xargs -0 swiftc -o "$out/check" "$root/TiMac/Emulator/BasicInterpreter.swift" "$root/TiMac/Emulator/ABasic.swift" "$root/TiMac/Emulator/TMS9900Disassembler.swift" "$root/TiMac/Utilities/UIntExtensions.swift" "$root/tools/abasic-check/main.swift"
"$out/check" "$@"
