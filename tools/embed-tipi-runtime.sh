#!/bin/bash
#
# Xcode Run Script phase: copy build/tipi-runtime (made by build-tipi-runtime.sh)
# into the app's Resources/TIPI and sign its executables and libraries, so the
# sandboxed app can run the built-in TIPI. See docs/tipi.md.
#

set -o errexit -o nounset -o pipefail

SRC=$SRCROOT/build/tipi-runtime
DST=$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/TIPI

if [ ! -x "$SRC/python/bin/python3" ]; then
  echo "warning: $SRC is missing: the built-in TIPI is left out. Run tools/build-tipi-runtime.sh <TIPI checkout>."
  rm -rf "$DST"
  exit 0
fi

rsync -a --delete "$SRC/" "$DST/"

if [ "${CODE_SIGNING_ALLOWED:-YES}" = NO ] || [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  exit 0
fi

TIMESTAMP=--timestamp=none
[ "$ACTION" = install ] && TIMESTAMP=--timestamp
SIGN=(codesign --force --options runtime $TIMESTAMP --sign "$EXPANDED_CODE_SIGN_IDENTITY")

# libraries first, then the interpreter, which runs sandboxed as a child of the app
find "$DST" -type f \( -name '*.so' -o -name '*.dylib' \) -print0 | xargs -0 "${SIGN[@]}"
"${SIGN[@]}" --entitlements "$SRCROOT/tools/tipi-helper.entitlements" "$DST"/python/bin/python3.*[0-9]
