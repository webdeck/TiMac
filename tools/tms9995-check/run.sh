#!/bin/sh
# Builds TMS9995.swift and TMS9900Instruction.swift with main.swift's stub CPU and bus, and checks the
# TMS9995's instructions, interrupts and cycle counts against its data manual (Table 9).
set -e
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
echo 'public struct Logger { public init(label: String) {}; public func info(_ s: @autoclosure () -> String) {}; public func warning(_ s: @autoclosure () -> String) {} }' > "$out/Logging.swift"
swiftc -parse-as-library -emit-module -emit-library -static -module-name Logging -emit-module-path "$out/Logging.swiftmodule" \
    -o "$out/libLogging.a" "$out/Logging.swift"
E=TiMac/Emulator
swiftc -Onone -I "$out" -L "$out" -lLogging -o "$out/check" $E/TMS9995.swift $E/TMS9900Instruction.swift $E/TMS9900Status.swift \
    $E/TMS9900Disassembler.swift TiMac/Utilities/UIntExtensions.swift tools/tms9995-check/stubs.swift tools/tms9995-check/main.swift
"$out/check"
