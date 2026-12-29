#!/usr/bin/env python3
"""Makes extended_basic_noload.rpk, a TI Extended BASIC 1.1 that doesn't look for DSK1.LOAD as it starts, for faster tests.

At >63A1 XB sets VDP >0371 to >FF; its only use is at >63C8, where a non-zero value runs "DSK1.LOAD". Zero goes straight
to * READY *, the way NEW does. RUN "DSK1.LOAD" still works.
  tools/make-noload-xb.py library/carts/LANGUAGE/BASIC/extended_basic.rpk library/carts/LANGUAGE/BASIC/extended_basic_noload.rpk
"""
import hashlib
import sys
import zipfile

GROM = "phm3026g.bin"
GROM_SHA1 = "ac30cc0ba075661b9c853b3fda47b4f4accbe25c"
FLAG = 0x03a4  # the >FF of ST >FF,RAM(>371)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with zipfile.ZipFile(sys.argv[1]) as source:
        files = {name: source.read(name) for name in source.namelist()}
    if hashlib.sha1(files.get(GROM, b"")).hexdigest() != GROM_SHA1:
        sys.exit("Not Extended BASIC 1.1: the SHA-1 of its " + GROM + " isn't " + GROM_SHA1)
    grom = bytearray(files[GROM])
    grom[FLAG] = 0
    files[GROM] = bytes(grom)
    files["meta-inf.xml"] = files["meta-inf.xml"].replace(b"Extended Basic<", b"Extended Basic (no DSK1.LOAD search)<")
    files.pop("softlist.xml", None)  # MAME's entry, with the original's hashes
    with zipfile.ZipFile(sys.argv[2], "x", zipfile.ZIP_DEFLATED) as result:
        for name, data in files.items():
            result.writestr(name, data)


main()
