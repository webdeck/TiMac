#!/usr/bin/env python3
"""Makes ccfdc_v89mg_title.bin, the CorComp Disk Controller Rev A's first DSR ROM without its title screen line.

The Millers Graphics DSR writes "DOS (C) 1986 MILLERS GRAPHICS" over the top of the TI title screen as it powers up. This
puts a JMP over the two loops that do it, as https://jedimatt42.com/4a/ccmgrom/ describes. The source is MAME's
ti99_ccfdc.zip, or ti99_complete.zip, which holds it.
  tools/make-corcomp-title-rom.py roms/ti99_complete.zip roms/ccfdc_v89mg_title.bin
"""
import hashlib
import io
import sys
import zipfile

SOURCE_SHA1 = "bd30103d80c43d4b35e0669145cef7b5c6b9813b"
RESULT_SHA1 = "d83d8ae8e8b3d6afa2221b292a4a5131da28cca5"
OFFSET = 0x0196             # >4196
OLD = b"\x02\x00\x00\x20"   # LI R0,>0020
JMP = b"\x10\x16"           # JMP >41C4, over the LI's first word; its second is never reached


def find_source(data):
    """The ROM, by its SHA-1, in a zip or a zip inside it."""
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for name in archive.namelist():
            contents = archive.read(name)
            if hashlib.sha1(contents).hexdigest() == SOURCE_SHA1:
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
        sys.exit("No ccfdc_v89mg.u1 in it: no file has the SHA-1 " + SOURCE_SHA1)
    rom = bytearray(source)
    assert rom[OFFSET:OFFSET + len(OLD)] == OLD
    rom[OFFSET:OFFSET + len(JMP)] = JMP
    assert hashlib.sha1(rom).hexdigest() == RESULT_SHA1
    with open(sys.argv[2], "xb") as file:
        file.write(rom)


main()
