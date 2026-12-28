# GPL disassembly

Checks `GPLDisassembler` in the GROM Explorer and the Module Explorer, and TMS9900 disassembly for Module Explorer ROM banks. Uses the TI-99/4A console GROMs from `ti99_4a.zip` and `extended_basic.rpk`.

## Standalone (fastest, for decoder changes)

1. Unzip `ti99_4a.zip` (inside `library/roms/ti99_complete.zip`) to a scratch folder.
2. In another scratch folder, write a `main.swift` that loads `994a_grom0.u500`–`994a_grom2.u502` at >0000, >2000, >4000 into a 24K array and prints `GPLDisassembler.disassemble(from:count:read:)` for an address given on the command line.
3. `swiftc -O -o gpldis main.swift <repo>/TiMac/Emulator/GPLDisassembler.swift`
4. Compare with the expected lines below. TI's 1982 console GROM listings (not in the repo) match line for line, apart from symbols and decimal constants.

## In the app

1. Launch with `-MCPServer YES -AutomationMenu YES`.
2. Window > GROM Explorer, click **Disassembly**, set the address to `0052`, then `0115`, `02BC` and `5156`.
3. `open` `extended_basic.rpk` (MCP). Window > Module Explorer, select **GROM 3**, click **Disassembly**: lines start at >6000 and decode as GPL. Select **ROM bank 0**: TMS9900 (`JMP`, `SZC`, `S`…). Switch back to **Hex**: the start snaps to a 16-byte row again.
4. Arrows (any explorer, in Disassembly): at >0052 in the GROM Explorer, **←** is disabled. **→** starts at >00AE (the line after the last one shown), **→** again at >010B, **←** back to >00AE. Typing `0115` disables **←**. In the Module Explorer's ROM bank 0, **→** goes from >6000 to >603C and **←** back to >6000; at `7FD0` the disassembly ends with the line at >7FFE (nothing at >8000 or later) and **→** is disabled.

## Expected

| Address | Expected |
|---|---|
| >0052 | `DCLR @>CE`, then `ST >70,@>1100`, `ST >9F,@>100` |
| >006E | `MOVE >0008 FROM ROM(>0451) TO VDP(0)` |
| >00BE | `ST >A0,RAM(@>70)` |
| >00C5 | `BR >00DC` |
| >0105 | `ST >05,YPT` |
| >0115 | `FMT`, indented `2(`, `'@>75'`, `)`, `17^`, `30<`, … `FEND`; then `SUB >12,YPT` at >0125 |
| >02BC | `MOVE >0001 FROM @>7D00(>6A) TO @>5F` |
| >02D0 | `MOVE >0001 FROM ROM(@>6A) TO @>5F` |
| >518B | `ST @>0D,RAM(@>1A)` |
| >5199 | `DCLR RAM(>01(>1A))`, then `ST @>0D,RAM(>03(>1A))`, `RTN` |
| >5170 | `BS >5187` (the branch stays in the instruction's 8K GROM) |

## Hex arrows

1. GROM Explorer, Hex, >0000: **←** disabled; **→** goes to >0100. Type `1E52`: **→** goes to >1F00 (the field shows it) and is then disabled; **←** goes to >1E00. Type `2052`: **←** goes to >2000 and is disabled (GROM 1's start).
2. Memory Explorer, CPU, type `FE80`: **→** goes to >FF00 and is disabled. SAMS Page, offset `0F80`: **→** goes to page >0001 offset >0080, **←** back to >0000:>0F80; at >0000:>0000 **←** is disabled.
3. VDP Explorer > VRAM, type `3F80`: the start becomes >3F00, the last row is >3FF0 and **→** is disabled. With an F18A unlocked (GLASSWORK, see `docs/debugging.md`), Memory tab, type `FFF0`: the start becomes >FF00 and **→** is disabled.
4. Module Explorer, ROM bank 0, Hex, >6000: **←** disabled. Type `7E40`: **→** goes to >7F00 and is disabled; **←** goes to >7E00.

Run 2026-12-18 (TiMac Test build, MCP tools): passed, except the F18A Memory tab and the standalone build (not run).
