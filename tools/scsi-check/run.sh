#!/bin/sh
# Checks the SCSI controller, devices and CD images without the app. See docs/scsi.md.
cd "$(dirname "$0")/../.." || exit 1
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
e=TiMac/Emulator
swiftc -O -swift-version 5 -o "$out/check" tools/scsi-check/main.swift $e/NCR5380.swift $e/SCSIDevices.swift $e/CDImage.swift \
    $e/ATADrive.swift $e/HFDC/CHDFile.swift 2>"$out/log" || { grep error: "$out/log"; exit 1; }
"$out/check"
