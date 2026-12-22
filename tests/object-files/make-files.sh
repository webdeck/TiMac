#!/bin/sh
# Assembles the test programs with xas99 into a folder outside the repo: make-files.sh <xas99.py> <folder>
set -e
[ -f "$1" ] && [ -n "$2" ] || { echo "usage: $0 <path to xas99.py> <output folder>"; exit 1; }
mkdir -p "$2"
xas=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); out=$(cd "$2" && pwd)
cd "$(dirname "$0")"
for f in hello plain caller sub ret gpl dsr; do python3 "$xas" -R "$f.a99" -o "$out/$f.obj"; done
python3 "$xas" -R -C hello.a99 -o "$out/hellocomp.obj"
sed 's/END  HELLO/END/' hello.a99 > "$out/noentry.a99"
python3 "$xas" -R "$out/noentry.a99" -o "$out/noentry.obj"
python3 "$xas" -R -i five.a99 -o "$out/FIVE"
# GAME and GAMF: the same program as a chain of two files, split at >A00C, whose lengths don't count the header
python3 -I - "$out" <<'P'
import sys
out = sys.argv[1] + "/"
body = open(out + "FIVE", "rb").read()[6:]
def image(more, load, data):
    return (b"\xff\xff" if more else b"\0\0") + len(data).to_bytes(2, "big") + load.to_bytes(2, "big") + data
open(out + "GAME", "wb").write(image(True, 0xa000, body[:12]))
open(out + "GAMF", "wb").write(image(False, 0xa00c, body[12:]))
P
ls "$out"
