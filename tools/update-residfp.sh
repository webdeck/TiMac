#!/bin/sh
# Makes the two headers libresidfp's configure normally generates (siddefs-fp.h and
# residfp/sidversion.h) and puts them in Packages/ReSIDfp/generated. Run it after moving the
# libresidfp submodule to a new tag. The values are what configure picks for clang on macOS.
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
PKG="$REPO/Packages/ReSIDfp"
SRC="$PKG/libresidfp/src"
AC="$PKG/libresidfp/configure.ac"
MAJ=$(sed -n 's/^m4_define(\[lib_major\], \[\([0-9]*\)\])/\1/p' "$AC")
MIN=$(sed -n 's/^m4_define(\[lib_minor\], \[\([0-9]*\)\])/\1/p' "$AC")
LEV=$(sed -n 's/^m4_define(\[lib_level\], \[\([0-9]*\)\])/\1/p' "$AC")
mkdir -p "$PKG/generated/residfp"
sed -e 's/@RESIDFP_BRANCH_HINTS@/1/' -e 's/@HAVE_BUILTIN_EXPECT@/1/' \
    -e 's/@RESIDFP_INLINING@/1/' -e 's/@RESIDFP_INLINE@/inline/' \
    -e "s/@PACKAGE_VERSION@/$MAJ.$MIN.$LEV/" \
    "$SRC/siddefs-fp.h.in" > "$PKG/generated/siddefs-fp.h"
sed -e "s/@LIB_MAJOR@/$MAJ/" -e "s/@LIB_MINOR@/$MIN/" -e "s/@LIB_LEVEL@/$LEV/" \
    "$SRC/residfp/sidversion.h.in" > "$PKG/generated/residfp/sidversion.h"
echo "libresidfp $MAJ.$MIN.$LEV ($(git -C "$PKG/libresidfp" rev-parse --short HEAD)): generated headers updated"
