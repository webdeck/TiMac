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
# Cartridges with two ROM banks: in order, inverted, and one whose second bank has its own listing
cd ../assembly-symbols
python3 "$xas" -q -R -b banks.a99 -L "$out/banks.lst" -S -E "$out/banks.sym" -o "$out/banks.bin"
python3 "$xas" -q -R -b one-bank.a99 -L "$out/one-bank.lst" -o "$out/one-bank.bin"
python3 - "$out" <<'END'
import sys, zipfile
out = sys.argv[1] + "/"
def read(name): return open(out + name, "rb").read()
def rpk(name, pcb, data):
    with zipfile.ZipFile(out + name + ".rpk", "w") as rpk:
        rpk.writestr(name + "c.bin", data)
        rpk.writestr("layout.xml", f'<romset version="1.0"><resources><rom id="r" file="{name}c.bin"/></resources><configuration>'
                     f'<pcb type="{pcb}"><socket id="rom_socket" uses="r"/></pcb></configuration></romset>')
first, second = (read(f"banks_b{bank}.bin").ljust(0x2000, b"\0") for bank in (0, 1))
rpk("banks", "paged378", first + second)
rpk("banksi", "paged379i", second + first)
rpk("one", "paged378", first + (bytes(0x100) + read("one-bank.bin")).ljust(0x2000, b"\0"))
END
# A GPL cartridge, with the xga99.py beside xas99.py
python3 "$(dirname "$xas")/xga99.py" -q -c -n TICKER ticker.gpl -L "$out/ticker.lst" -S -E "$out/ticker.sym" -o "$out/ticker.rpk"
