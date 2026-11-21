#!/bin/sh
#
# Builds FinalGROM99.rpk: the FinalGROM 99 cartridge's TI-side programs (image browser, GROM
# wrapper and help viewer), assembled from github.com/endlos99/finalgrom99 with the xdt99 tools.
# The emulator's "finalgrom99" board (FinalGROM99Board.swift) supplies the rest of the cartridge.
#
# Usage: tools/make-finalgrom99-rpk.sh <empty scratch directory>
# Writes TI994A/Resources/FinalGROM99.rpk, which the app bundles.

set -e

FG99_COMMIT=26c223f6b9321d97356ffcd9719d2665f1070237    # finalgrom99 master (firmware 1.3 TI sources)
XDT99_COMMIT=a77bd3183ff64baacc490dc9cd80b6c7552037ec   # xdt99 3.6.5 (Python 3)
XDT99_LIB_TAG=2.0.1                                     # Last release with the .a99 VDP library the sources copy

if [ -z "$1" ]; then
    echo "usage: $0 <empty scratch directory>" >&2
    exit 1
fi
REPO=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"
SCRATCH=$(cd "$1" && pwd)

git clone -q https://github.com/endlos99/finalgrom99 "$SCRATCH/finalgrom99"
git -C "$SCRATCH/finalgrom99" checkout -q "$FG99_COMMIT"
git clone -q https://github.com/endlos99/xdt99 "$SCRATCH/xdt99"
git -C "$SCRATCH/xdt99" checkout -q "$XDT99_COMMIT"

# Assemble in a separate directory holding only the sources
BUILD="$SCRATCH/build"
mkdir -p "$BUILD/lib" "$BUILD/rpk"
cp "$SCRATCH"/finalgrom99/ti/*.a99 "$SCRATCH"/finalgrom99/ti/grom.gpl "$BUILD/"
for f in vsbw vmbw vmbr vsbmw vwtr; do
    git -C "$SCRATCH/xdt99" show "$XDT99_LIB_TAG:lib/$f.a99" > "$BUILD/lib/$f.a99"
done
cd "$BUILD"
python3 "$SCRATCH/xdt99/xas99.py" menu.a99 -q -b -R -I lib
python3 "$SCRATCH/xdt99/xas99.py" help.a99 -q -b -R -I lib
python3 "$SCRATCH/xdt99/xga99.py" grom.gpl

cp menu.bin rpk/fg99menu.bin
cp help.bin rpk/fg99help.bin
cp grom.gbc rpk/fg99grom.bin
cp "$SCRATCH/finalgrom99/COPYING" rpk/COPYING

cat > rpk/layout.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<romset version="1.0">
   <resources>
      <rom id="menu" file="fg99menu.bin"/>
      <rom id="grom" file="fg99grom.bin"/>
      <rom id="help" file="fg99help.bin"/>
   </resources>
   <configuration>
      <pcb type="finalgrom99">
         <socket id="rom_socket" uses="menu"/>
         <socket id="grom_socket" uses="grom"/>
         <socket id="help_socket" uses="help"/>
      </pcb>
   </configuration>
</romset>
XML

cat > rpk/meta-inf.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<meta-inf>
   <name>FinalGROM 99</name>
   <year>2017</year>
   <dist>Ralph Benzinger</dist>
</meta-inf>
XML

cat > rpk/README.txt <<TXT
FinalGROM 99 for the TI994A emulator

The emulator's "finalgrom99" PCB type emulates the FinalGROM 99 cartridge's microcontroller and
CPLD, with a folder on the Mac as its SD card. This file holds the cartridge's TI-side programs:

  fg99menu.bin  image browser (ti/menu.a99, browser.a99, sort.a99), loaded at ROM >6000
  fg99grom.bin  GROM wrapper (ti/grom.gpl), GROM >6000
  fg99help.bin  help viewer (ti/help.a99)

Source: https://github.com/endlos99/finalgrom99 commit $FG99_COMMIT
Copyright (c) 2017 Ralph Benzinger. Released under the GNU General Public License v3 (COPYING).
Assembled with xdt99 (https://github.com/endlos99/xdt99) commit $XDT99_COMMIT,
with the VDP library from xdt99 $XDT99_LIB_TAG. Built by tools/make-finalgrom99-rpk.sh.
TXT

rm -f "$REPO/TI994A/Resources/FinalGROM99.rpk"
cd rpk
zip -q -X "$REPO/TI994A/Resources/FinalGROM99.rpk" layout.xml meta-inf.xml fg99menu.bin fg99grom.bin fg99help.bin README.txt COPYING
echo "Wrote $REPO/TI994A/Resources/FinalGROM99.rpk"
