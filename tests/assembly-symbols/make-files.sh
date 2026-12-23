#!/bin/sh
# Assembles the test programs with their listings: make-files.sh <xas99.py> <folder>
set -e
"$(dirname "$0")/../object-files/make-files.sh" "$1" "$2"
xas=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); out=$(cd "$2" && pwd)
cd "$(dirname "$0")/../object-files"
for f in caller sub; do python3 "$xas" -q -R "$f.a99" -L "$out/$f.lst" -S -o "$out/$f.obj"; done
# Without -S, a symbol file only, and an option 5 program's listing
python3 "$xas" -q -R hello.a99 -L "$out/hello.lst" -o "$out/hello.obj"
mkdir -p "$out/equ" "$out/old"
python3 "$xas" -q -R hello.a99 -E "$out/equ/hello.sym" -o "$out/equ/hello.obj"
python3 "$xas" -q -R -i five.a99 -L "$out/GAME.lst" -o "$out/FIVE"
# A listing of an older sub.a99
cp "$out/sub.obj" "$out/old/sub.obj"
sed 's/ 0585 / 0586 /' "$out/sub.lst" > "$out/old/sub.lst"
# A GPL cartridge, with the xga99.py beside xas99.py
python3 "$(dirname "$xas")/xga99.py" -q -c -n TICKER ../assembly-symbols/ticker.gpl -L "$out/ticker.lst" -S -E "$out/ticker.sym" -o "$out/ticker.rpk"
