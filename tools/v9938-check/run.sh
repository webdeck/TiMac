#!/bin/sh
# Builds Packages/PICO9918Core with main.c and runs it.
set -e
PKG="$(cd "$(dirname "$0")/../../Packages/PICO9918Core" && pwd)"
CORE="$PKG/pico9918-core/src"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
# The defines and sources are Package.swift's
clang -std=gnu11 -O1 -w -fsanitize=address,undefined -o "$OUT/check" \
    -DPICO9918_ASSET_PIXEL_SIZE=2 -DPICO9918_STATIC -DPICO9918_TEXT80_8BPP=1 -DPICO9918_V9938_BASE=1 -DTMS9900_STEP_HOOK=1 \
    -I "$PKG/include" -I "$CORE" -I "$CORE/gpu" -I "$CORE/platform" -I "$PKG/generated" \
    "$(dirname "$0")/main.c" "$PKG"/shim/*.c "$PKG"/generated/overlay/*.c "$CORE"/v9938/*.c \
    "$CORE"/pico9918*.c "$CORE"/overlay/*.c "$CORE/gpu/gpu.c" "$CORE/gpu/tms9900.c"
"$OUT/check"
