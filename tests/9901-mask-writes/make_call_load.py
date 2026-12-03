#!/usr/bin/env python3
"""9901 mask-write test program: prints Extended BASIC CALL LOAD lines that load it.

Hand-assembled TMS9900 code at >3000. With R12 = 0 it turns the CS2 motor off
(SBZ 23, pin P7), then writes INT15's mask bit (SBO 15). The second write must not
reach P7: CS2's motor stays off. See README.md.
"""

PROGRAM = [
    ("02E0 3100", "LWPI >3100"),
    ("0300 0000", "LIMI 0"),
    ("020C 0000", "LI   R12,0"),
    ("1E17",      "SBZ  23        CS2 motor off"),
    ("1D0F",      "SBO  15        INT15 mask on; must not turn the motor on"),
    ("10FF",      "JMP  $"),
]

data = []
for words, _ in PROGRAM:
    for w in words.split():
        data += [int(w[:2], 16), int(w[2:], 16)]
print("CALL INIT")
print("CALL LOAD(%d,%s)" % (0x3000, ",".join(str(b) for b in data)))
# REF/DEF entry "T     " -> >3000 at >3FF8, and >2004 (start of the table) pointing at it
print("CALL LOAD(16376,84,32,32,32,32,32,48,0)")
print("CALL LOAD(8196,63,248)")
print('CALL LINK("T")')
