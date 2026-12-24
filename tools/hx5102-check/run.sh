#!/bin/sh
# Checks the 8272A by itself, then the HX5102 with its ROMs (a folder with ti_hx5102.zip's files, optional): it formats a
# blank disk, writes a file and reads it back over the Hexbus. See docs/hx5102.md.
#   tools/hx5102-check/run.sh [folder]
roms=$(cd "${1:-/nonexistent}" 2>/dev/null && pwd)
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
echo 'public struct Logger { public init(label: String) {}; public func info(_ s: @autoclosure () -> String) {}; public func warning(_ s: @autoclosure () -> String) {} }' > "$out/Logging.swift"
swiftc -parse-as-library -emit-module -emit-library -static -module-name Logging -emit-module-path "$out/Logging.swiftmodule" \
    -o "$out/libLogging.a" "$out/Logging.swift" || exit 1
E=TiMac/Emulator
swiftc -O -I "$out" -L "$out" -lLogging -o "$out/check" $E/I8272A.swift $E/HX5102.swift $E/Hexbus.swift $E/TMS9995.swift \
    $E/TMS9900Instruction.swift $E/TMS9900Status.swift $E/TMS9900Disassembler.swift TiMac/Utilities/UIntExtensions.swift \
    $E/HFDC/EmulatedScheduler.swift $E/HFDC/FloppyDrive.swift $E/HFDC/FloppyImage.swift $E/HFDC/HDC9234.swift $E/HFDC/MFMHardDisk.swift $E/HFDC/CHDFile.swift \
    $E/HFDC/TI99DiskFormats.swift $E/HFDC/HFEFormat.swift $E/HFDC/DiskImageFormats.swift $E/HFDC/DiskCommandLog.swift \
    tools/tms9995-check/stubs.swift tools/hx5102-check/drive-stubs.swift tools/hx5102-check/main.swift 2>"$out/log" \
    || { grep error: "$out/log" | sort -u; exit 1; }
"$out/check" $roms
