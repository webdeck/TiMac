#!/bin/sh
# Builds and runs main.swift against TiMac/Emulator/BasicInterpreter.swift.
# TISectorDecoder.radix100 is copied from the app's source, so numbers read as the app reads them;
# the detokenizer is stubbed (tokens print as hex).
set -e
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
{
    echo 'import Foundation'
    echo 'enum TISectorDecoder {'
    echo '    static func ascii<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 { String(bytes.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." }) }'
    # From "static func radix100(" to its closing brace at 4 spaces
    awk '/static func radix100\(/ { on = 1 } on { print } on && /^    }$/ { exit }' TiMac/Emulator/HFDC/TISectorDecoder.swift
    echo '}'
    echo 'enum TIFileDecoder { static func detokenize(_ t: [UInt8], isBasicII: Bool = false) -> (String, Bool) { (t.map { String(format: "%02X", $0) }.joined(separator: " "), false) } }'
} > "$out/decoders.swift"
swiftc -o "$out/check" TiMac/Emulator/BasicInterpreter.swift tools/basic-reader-check/main.swift "$out/decoders.swift"
"$out/check"
