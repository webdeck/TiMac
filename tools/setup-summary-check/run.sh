#!/bin/sh
# Checks the descriptions of sample setups, and that SetupSummary.swift knows every console, card and drive.
# tools/build-test-app.sh runs names.py.
set -e
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -o "$out/check" TiMac/Emulator/HFDC/SetupSummary.swift tools/setup-summary-check/main.swift
"$out/check"
python3 tools/setup-summary-check/names.py
echo "names match the app's"
