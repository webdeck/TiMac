#!/usr/bin/env python3
"""Makes the TI-99/4A Hexbus Interface's 8K DSR ROM, hexbus-4a-dsr.bin, from P1700R0.ROM (on The Cyc CD).

P1700R0.ROM isn't a dump: someone retyped TI's DSR listing (September 19, 1983) and assembled it for >A000. This drops its
6-byte header, moves its addresses to >4000 and corrects the slips. docs/hx5102.md has the evidence for them.
  tools/make-hexbus-rom.py P1700R0.ROM library/roms/hexbus-4a-dsr.bin
"""
import base64
import hashlib
import sys

SOURCE_SHA1 = "a7cd7e92bca7712f15bfa379944e325b8a7f7c70"
RESULT_SHA1 = "a50f14650c8b36d32389c4ca55678ec656d75149"

# The words of the ROM that are addresses, a bit each
ADDRESS_WORDS = base64.b64decode(
    "dPr/mjHGGMMgCAAAANy2bQIAJEAlggAUAAAACIBEAAAAIhUAAEAk+p+IiAAAEAAAoAACAAACAAAIAAAEAAAkUgCFFJKkqgAAIACg"
    "BAIEIIAACFBKieBDAFABBAAEBCUgAoUiASWFlAQABZAAlAIAIAkFAhQIkqAqIQSJAChUIQQBoAQoBAEACgBIJUCBEEAReEABkQCq"
    "AABQkqAQgYggRQAAIAAAAAEAfAWoEgQAERERERGBIAUgIhARIoikoAhAFKBAUAggSQEABABAIFUAAAAAAAAAAIAIAQAAAAAAAAAA"
    "AASqUkqCCAEAEBQIgAgACAAQQApQJEIgKECSCAIUEQQKRIEgACAgAgqAgsAQAZgCICkJKQHyCSJBFQAAABAgSQQggAAFAiIqAgAg"
    "BCAAASgAEIAIRJQkBBAhhECECAIEEEioQBKIiAhBUCAAAAAAAAAAUABAChSIgIQHAICAEAAEAEAACAEAIAAAAEAAAAUKhEIAAAAA"
    "AAAACAKBAAAAAAiAAAAABQoSlBAAAAAAUEhAAqiCKBASRQCAEEAE")

# (offset, word)
CORRECTIONS = [
    (0x00e8, 0x40ee),  # subprogram >13's link was to itself
    (0x0118, 0x4010),  # B @INTROM, not @INTRAM, for the interrupt
    (0x022e, 0x0455),  # B *R5, not BL
    (0x0330, 0xd0ef),  # MOVB to R3, not R4
    (0x0334, 0x0283),  # CI, not LI
    (0x0370, 0xc1c0),  # MOV, not MOVB
    (0x03a8, 0x0280),  # CI R0, not R10
    (0x045c, 0x4c53),  # 'LS', SL reversed as the others are
    (0x074e, 0x1610),  # JNE, not JEQ: returned without saving when the drive says it can save
    (0x07fe, 0xd920),  # MOVB, not MOV
    (0x090c, 0x493c),  # DELETE of a file not open looped to itself, not to DELET2
    (0x0b0a, 0xd024),  # MOVB, not MOV
    (0x0b12, 0xd024),  # MOVB, not MOV, which read the other half of the buffer length
    (0x0b54, 0x4de0),  # @H0800 (in a subprogram), not @H8000 (circular interrupt)
    (0x0b58, 0xc1a4),  # MOV to R6, the count, not R5
    (0x0c08, 0x4de0),  # @H0800, not @H8000
    (0x0cce, 0xd0a0),  # MOVB to R2, the value that pulls HSK low, not R1
    (0x0d5a, 0x1e04),  # SBZ 4, not 5: reads the data, not the status
    (0x119a, 0x06a0),  # BL @SETINH, not B: it returns
    (0x14b4, 0x0206),  # LI R6, not R5
    (0x14e2, 0x1302),  # JEQ over the next instruction, not to itself
    (0x151c, 0x1c00),  # 28*256, not 28256
    (0x1746, 0x0280),  # CI, not LI
    (0x1764, 0x0281),  # CI, not LI
    (0x17e4, 0x0224),  # AI R4,->E0, not R3,>E0
    (0x17e6, 0xff20),
    (0x1874, 0x0460),  # B, not BL
]


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], "rb") as file:
        source = file.read()
    if hashlib.sha1(source).hexdigest() != SOURCE_SHA1:
        sys.exit("Not P1700R0.ROM: its SHA-1 isn't " + SOURCE_SHA1)
    rom = bytearray(source[6:])
    for i, bits in enumerate(ADDRESS_WORDS):
        for bit in range(8):
            if bits >> bit & 1:
                # ENTER1, in the copy TI ran at >A000, wraps from >168C to >B68C
                rom[i * 16 + bit * 2] = (rom[i * 16 + bit * 2] - 0x60) & 0xff
    for offset, word in CORRECTIONS:
        rom[offset:offset + 2] = word.to_bytes(2, "big")
    # The VDP's write port is at >8C00 (@>FFFE(R15)), not >9C00, the GROMs'
    for offset in range(0, len(rom), 2):
        if rom[offset:offset + 2] == b"\x0f\xfe":
            rom[offset] = 0xff
    if hashlib.sha1(rom).hexdigest() != RESULT_SHA1:
        sys.exit("The result isn't the ROM TiMac knows, so nothing was written")
    with open(sys.argv[2], "xb") as file:
        file.write(rom)


main()
