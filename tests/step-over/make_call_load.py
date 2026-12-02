#!/usr/bin/env python3
"""Step Over test program: prints Extended BASIC CALL LOAD lines that load it.

Hand-assembled TMS9900 code at >3000 (clear of CALL INIT's support code at >2000).
Main workspace >3100, stack >3200 (R10), RAM save word >3300. See README.md.
"""

# address: [(words, source)]
PROGRAM = {
    0x3000: [
        ("02E0 3100", "LWPI >3100"),
        ("020A 3200", "LI   R10,>3200      stack"),
        ("0300 0000", "LIMI 0"),
        ("06A0 3060", "T1   BL @S1         -> 3010  plain RT"),
        ("06A0 3062", "T2   BL @S2         -> 3018  MOV *R11+ x2, RT"),
        ("1111 2222", "     DATA >1111,>2222"),
        ("06A0 3068", "T3   BL @S3         -> 301C  MOV R11,R12; B *R12"),
        ("06A0 306C", "T4   BL @S4         -> 3020  push, nested BL, pop, RT"),
        ("06A0 3078", "T5   BL @S5         -> 3024  save to RAM, R11 clobbered, restore to R12"),
        ("06A0 3086", "T6   BL @S6         -> 302A  B @2(R11)"),
        ("3333",      "     DATA >3333"),
        ("06A0 308A", "T7   BL @S7         -> 302E  hard-coded B @>302E (fallback)"),
        ("0420 30A0", "T8   BLWP @V1       -> 3032  plain RTWP"),
        ("0420 30A4", "T9   BLWP @V2       -> 3038  MOV *R14+, RTWP"),
        ("4444",      "     DATA >4444"),
        ("0420 30A8", "T10  BLWP @V3       -> 303C  interrupts inside"),
        ("2C40",      "T11  XOP R0,1       -> 303E  XOP 1 (vector >0044: >FFD8, >FFF8)"),
        ("0300 0002", "LIMI 2"),
        ("06A0 308E", "T12  BL @S8         -> 3046  interrupts during a BL"),
        ("0300 0000", "LIMI 0"),
        ("10FF",      "JMP  $"),
    ],
    0x3060: [
        ("045B",      "S1:  RT"),
        ("C03B C03B", "S2:  MOV *R11+,R0 x2"),
        ("045B",      "     RT"),
        ("C30B 045C", "S3:  MOV R11,R12; B *R12"),
        ("064A C68B", "S4:  DECT R10; MOV R11,*R10"),
        ("06A0 3060", "     BL @S1"),
        ("C2FA 045B", "     MOV *R10+,R11; RT"),
        ("C80B 3300", "S5:  MOV R11,@>3300"),
        ("06A0 3060", "     BL @S1"),
        ("C320 3300", "     MOV @>3300,R12"),
        ("045C",      "     B *R12"),
        ("046B 0002", "S6:  B @2(R11)"),
        ("0460 302E", "S7:  B @>302E"),
        ("0201 4000", "S8:  LI R1,>4000"),
        ("0601 16FE", "     DEC R1; JNE $-2"),
        ("045B",      "     RT"),
    ],
    0x30A0: [
        ("3120 30B0", "V1:  WP, PC"),
        ("3140 30B2", "V2:  WP, PC"),
        ("3160 30B6", "V3:  WP, PC"),
    ],
    0x30B0: [
        ("0380",      "V1:  RTWP (also the XOP target)"),
        ("C03E 0380", "V2:  MOV *R14+,R0; RTWP"),
        ("0300 0002", "V3:  LIMI 2"),
        ("0201 4000", "     LI R1,>4000"),
        ("0601 16FE", "     DEC R1; JNE $-2"),
        ("0300 0000", "     LIMI 0"),
        ("0380",      "     RTWP"),
    ],
    0xFFF8: [
        ("0460 30B0", "XOP 1 entry: B @>30B0"),
    ],
}

# Labels the code branches to, checked against where they land
LABELS = {0x3060: "S1", 0x3062: "S2", 0x3068: "S3", 0x306C: "S4", 0x3078: "S5",
          0x3086: "S6", 0x308A: "S7", 0x308E: "S8", 0x30B0: "V1", 0x30B2: "V2", 0x30B6: "V3"}


def words_at():
    out = {}
    for base, lines in PROGRAM.items():
        addr = base
        for words, source in lines:
            label = source.split(":")[0]
            if addr in LABELS:
                assert label == LABELS[addr], f"{LABELS[addr]} expected at >{addr:04X}, found {source!r}"
            for w in words.split():
                out[addr] = int(w, 16)
                addr += 2
    return out


def main():
    words = words_at()
    assert words[0x304A] == 0x10FF and max(a for a in words if a < 0x3060) == 0x304A
    print("CALL INIT")
    for base, lines in PROGRAM.items():
        data = []
        addr = base
        while addr in words:
            data += [words[addr] >> 8, words[addr] & 0xFF]
            addr += 2
        for i in range(0, len(data), 16):  # short enough for XB's input line
            a = base + i
            print("CALL LOAD(%d,%s)" % (a - 0x10000 if a >= 0x8000 else a, ",".join(map(str, data[i:i + 16]))))


if __name__ == "__main__":
    main()
