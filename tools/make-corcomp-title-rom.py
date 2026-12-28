#!/usr/bin/env python3
"""Makes the CorComp Disk Controller Rev A's first DSR ROM without its title screen line.

The Millers Graphics DSR writes "DOS (C) 1986 MILLERS GRAPHICS" over the top of the TI title screen as it powers up. This
puts a JMP over the two loops that do it, as https://jedimatt42.com/4a/ccmgrom/ describes. The source is MAME's ROM
(October 23, 1986), in ti99_ccfdc.zip or ti99_complete.zip, which holds it, or that page's older one (October 11), a .bin.
  tools/make-corcomp-title-rom.py library/roms/ti99_complete.zip library/roms/ccfdc_v89mg_title.bin
  tools/make-corcomp-title-rom.py library/roms/cc_mgbank1.bin library/roms/cc_mgbank1_title.bin
"""
import hashlib
import io
import sys
import zipfile

# The SHA-1 of each source, and of what it makes
RESULTS = {
    "bd30103d80c43d4b35e0669145cef7b5c6b9813b": "d83d8ae8e8b3d6afa2221b292a4a5131da28cca5",     # MAME's
    "c302bca4c3a39ab41928c7b6f2e0d9aaee1283cb": "c9b1414253421f37a86a83c839d194c591684ad1",     # the page's
}
OFFSET = 0x0196             # >4196
OLD = b"\x02\x00\x00\x20"   # LI R0,>0020
JMP = b"\x10\x16"           # JMP >41C4, over the LI's first word; its second is never reached


def find_source(data):
    """The ROM, by its SHA-1: the file itself, or in a zip or a zip inside it."""
    if hashlib.sha1(data).hexdigest() in RESULTS:
        return data
    if not zipfile.is_zipfile(io.BytesIO(data)):
        return None
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for name in archive.namelist():
            contents = archive.read(name)
            if hashlib.sha1(contents).hexdigest() in RESULTS:
                return contents
            if name.lower() == "ti99_ccfdc.zip":
                return find_source(contents)
    return None


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], "rb") as file:
        source = find_source(file.read())
    if source is None:
        sys.exit("Not the ROM, and it isn't in it: nothing has the SHA-1 " + " or ".join(RESULTS))
    rom = bytearray(source)
    assert rom[OFFSET:OFFSET + len(OLD)] == OLD
    rom[OFFSET:OFFSET + len(JMP)] = JMP
    assert hashlib.sha1(rom).hexdigest() == RESULTS[hashlib.sha1(source).hexdigest()]
    with open(sys.argv[2], "xb") as file:
        file.write(rom)


main()
