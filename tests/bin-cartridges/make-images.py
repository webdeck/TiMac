#!/usr/bin/env python3
"""Writes small .bin cartridges that exercise every loading rule: make-images.py <folder>

Each ROM's program copies what it finds to scratchpad RAM, to read with the MCP `peek` tool:
  >8320  the word at >6100 after selecting bank 0 (>B0nn, nn = the bank's place in the file)
  >8322  the same after selecting bank 1
  >8324  RAM bank 0's counter at >7100 before this run, >8326 after it (RAM images only)
  >8328  RAM bank 1's counter after this run
"""
import struct
import sys
from pathlib import Path

BANK = 0x2000
READ_BANKS = [0x04E0, 0x6000, 0xC820, 0x6100, 0x8320,       # CLR @>6000, MOV @>6100,@>8320
              0x04E0, 0x6002, 0xC820, 0x6100, 0x8322]
COUNT_RAM = [0xC820, 0x7100, 0x8324, 0x05A0, 0x7100, 0xC820, 0x7100, 0x8326,    # MOV, INC @>7100, MOV
             0x04E0, 0x6802, 0x05A0, 0x7100, 0xC820, 0x7100, 0x8328]            # CLR @>6802: RAM bank 1
COUNT_ON = [0x05A0, 0x7102, 0x16FD, 0x05A0, 0x7100, 0x10FA]     # INC @>7102, JNE, INC @>7100, JMP: counts forever
WRITE_GRAM = [0x0200, 0x6100, 0xD800, 0x9C02, 0x06C0, 0xD800, 0x9C02,           # GROM address >6100
              0x0201, 0x5A00, 0xD801, 0x9C00]                                   # MOVB >5A there


def put(image, at, data):
    image[at:at + len(data)] = data


def rom(name, banks, headers=None, mode=0, extra=()):
    """`headers` lists the banks with a header (all by default)."""
    code = [0x0300, 0x0000, 0x02E0, 0x8300, *READ_BANKS, *extra, 0x10FF]        # LIMI 0, LWPI >8300 ... JMP $
    image = bytearray(banks * BANK)
    for bank in range(banks):
        page = bytearray(BANK)
        if headers is None or bank in headers:
            put(page, 0, struct.pack(">BBBBHHHH", 0xAA, 1, 0, mode, 0, 0x6010, 0, 0))
        put(page, 0x10, struct.pack(">HHB", 0, 0x6040, len(name)) + name.encode())
        put(page, 0x40, struct.pack(f">{len(code)}H", *code))
        put(page, 0x100, struct.pack(">H", 0xB000 | bank))
        put(image, bank * BANK, page)
    return image


def grom(name, mode=0):
    image = bytearray(BANK)
    put(image, 0, struct.pack(">BBBBHHHH", 0xAA, 1, 0, mode, 0, 0x6010, 0, 0))
    put(image, 0x10, struct.pack(">HHB", 0, 0x6040, len(name)) + name.encode())
    put(image, 0x40, bytes([0xBF, 0x20, 0x47, 0x52, 0x05, 0x60, 0x44]))         # GPL: DST @>8320,>4752; B >6044
    return image


def main():
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    pair = rom("PAIR", 2)
    images = {
        "single.bin": rom("SINGLE", 1),
        "normal-8.bin": rom("NORMAL", 4),
        "first.bin": rom("FIRST", 4, headers=[0]),
        "last.bin": rom("LAST", 4, headers=[3]),        # inverted: its header is only in the last bank
        "both-9.bin": rom("BOTH9", 4),                  # inverted by name
        "strike3.bin": rom("STRIKE3", 4),               # normal: no separator before the 3
        "pairC.bin": pair[:BANK],
        "pairD.bin": pair[BANK:],
        "setG.bin": grom("SETG"),
        "setC.bin": rom("SETC", 1, headers=[]),         # needs setG.bin
        "lonelyC.bin": rom("LONELYC", 1, headers=[]),   # its G file is missing
        "titoad.bin": rom("TITOAD", 1),                 # ends in D, but a cartridge of its own
        "ram-8.bin": rom("RAM", 2, mode=ord("R"), extra=COUNT_RAM),
        "count.bin": rom("COUNT", 1, mode=ord("R"), extra=COUNT_ON),
        "gramG.bin": grom("GRAMG", mode=ord("X")),
        "gramC.bin": rom("GRAMC", 1, extra=WRITE_GRAM),
        "junk.bin": bytearray(range(256)) * 32,
        "hugeG.bin": bytearray(6 * BANK),
    }
    for name, image in images.items():
        (folder / name).write_bytes(image)


main()
