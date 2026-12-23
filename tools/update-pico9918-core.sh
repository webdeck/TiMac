#!/bin/sh
# Regenerates the files pico9918-core's CMake build normally makes (the build config
# header and the overlay image arrays, made from PNGs by Python) and copies them into
# Packages/PICO9918Core. Run it after moving the pico9918-core submodule to a new commit.
#
# Needs cmake and python3. The options match the cSettings in Packages/PICO9918Core/Package.swift.
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
PKG="$REPO/Packages/PICO9918Core"
CORE="$PKG/pico9918-core"
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT

cmake -S "$CORE" -B "$BUILD" \
    -DPICO9918_RUNTIME_CHIP=ON \
    -DPICO9918_V9938_BASE=ON \
    -DPICO9918_TEXT80_8BPP=ON \
    -DPICO9918_DEBUG_API=ON \
    -DPICO9918_LAYER_MASK=ON \
    -DPICO9918_STEP_CALLBACK=ON \
    -DPICO9918_SINGLE_INSTANCE=OFF \
    -DPICO9918_PORTABLE_CODEGEN=ON \
    -DPICO9918_EXAMPLES=OFF
# The overlay arrays are made as part of the build
cmake --build "$BUILD" -j 8 > "$BUILD/build.log"

cp "$BUILD/src/pico9918_build_config.h" "$PKG/include/pico9918_build_config.h"
rm -rf "$PKG/generated/overlay"
mkdir -p "$PKG/generated/overlay"
cp "$BUILD"/src/overlay/bmp_*.c "$BUILD"/src/overlay/bmp_*.h "$PKG/generated/overlay/"

echo "pico9918-core $(git -C "$CORE" rev-parse --short HEAD): generated files updated"
echo "Check the C defines in $BUILD/src/CMakeFiles/pico9918_core.dir/flags.make against Package.swift:"
grep C_DEFINES "$BUILD/src/CMakeFiles/pico9918_core.dir/flags.make"
