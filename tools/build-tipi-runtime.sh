#!/bin/bash
#
# Build the runtime for the app's built-in TIPI into build/tipi-runtime:
#   python/  standalone CPython (python-build-standalone) with TIPI's packages
#   tipi/    services/, htdocs/ and setup/bin from a TIPI checkout (TIPI_REPO)
#   xdt99/   xdt99 (TIPI.SECTORS, BASIC conversion)
# The Xcode build copies it into TiMac.app/Contents/Resources/TIPI and signs it.
# See docs/tipi.md.
#
# Usage: tools/build-tipi-runtime.sh <TIPI checkout of jedimatt42/tipi main>
#

set -o errexit -o nounset -o pipefail

PY_RELEASE=20261124
PY_VERSION=3.15.2
PY_SHA256=ca5a25ce351817d7c6fcc7c2f2c327ec28c540f728d2a5c8b4e380ed92c68936
XDT99_TAG=3.6.5

TIPI_SRC=$(cd "${1:?usage: $0 <TIPI checkout>}" && pwd)
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/build/tipi-runtime
CACHE=$ROOT/build/cache

[ -f "$TIPI_SRC/services/TipiService.py" ] || { echo "$TIPI_SRC is not a TIPI checkout"; exit 1; }
[ -f "$TIPI_SRC/services/libtipi_web/sha1/sha1.c" ] \
  || git clone https://github.com/clibs/sha1.git "$TIPI_SRC/services/libtipi_web/sha1"

rm -rf "$OUT"
mkdir -p "$OUT" "$CACHE"

# Python
TARBALL=cpython-$PY_VERSION+$PY_RELEASE-aarch64-apple-darwin-install_only.tar.gz
if [ ! -f "$CACHE/$TARBALL" ]; then
  curl -fL -o "$CACHE/$TARBALL.part" \
    "https://github.com/astral-sh/python-build-standalone/releases/download/$PY_RELEASE/${TARBALL//+/%2B}"
  mv "$CACHE/$TARBALL.part" "$CACHE/$TARBALL"
fi
echo "$PY_SHA256  $CACHE/$TARBALL" | shasum -a 256 -c -
tar -xzf "$CACHE/$TARBALL" -C "$OUT"   # creates python/
PY=$OUT/python/bin/python3

# TIPI's packages (the PI-only, dev-only and unused ones left out)
"$PY" -m pip install --quiet --disable-pip-version-check --no-warn-script-location \
  crccheck==0.6 netifaces==0.10.6 'unidecode>=1.1.1' 'jmespath>=1.0.1' pyyaml \
  -r "$TIPI_SRC/htdocs/requirements.txt" \
  "$TIPI_SRC/services/libtipi_web"

# TIPI itself
mkdir -p "$OUT/tipi/setup"
rsync -a --exclude ENV --exclude build --exclude '*.egg-info' --exclude __pycache__ --exclude .DS_Store \
  "$TIPI_SRC/services" "$TIPI_SRC/htdocs" "$OUT/tipi/"
rsync -a "$TIPI_SRC/setup/bin" "$OUT/tipi/setup/"
cp "$TIPI_SRC/version.txt" "$TIPI_SRC/branch.txt" "$OUT/tipi/"   # the web UI's About page
git -C "$TIPI_SRC" rev-parse HEAD >"$OUT/tipi/COMMIT"
cp "$ROOT/tools/tipi-launch.py" "$OUT/tipi/launch.py"

# xdt99
git clone --quiet --depth 1 --branch "$XDT99_TAG" https://github.com/endlos99/xdt99.git "$OUT/xdt99"
rm -rf "$OUT/xdt99/.git" "$OUT/xdt99/test" "$OUT/xdt99/examples" "$OUT/xdt99/doc" "$OUT/xdt99/ide"

# precompiled bytecode can't be written once the app is signed
"$PY" -m compileall -q "$OUT" >/dev/null || true

# not needed at run time
LIB=$OUT/python/lib/python$(echo $PY_VERSION | cut -d. -f1-2)
rm -rf "$OUT/python/include" "$OUT/python/share" "$OUT/python/lib/"{tcl,tk,itcl,thread}* "$OUT/python/lib/"libtcl* \
  "$LIB/"{idlelib,tkinter,turtledemo,ensurepip,test} "$LIB/lib-dynload/"_tkinter* "$LIB/site-packages/"pip* "$LIB/"config-* \
  "$OUT/python/lib/"libpython* "$OUT/python/bin/"{idle*,pip*,pydoc*,python3-config,python*-config}

echo "Built $OUT ($(du -sh "$OUT" | cut -f1))"
