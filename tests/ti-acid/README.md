# TI-ACID

Wavemotion's emulator test cartridge, version 0.7 (github.com/wavemotion-dave/ti-acid, commit 8b96b35): `library/FinalGROM99/Tools/Test/TI-ACID8.bin`, from the FinalGROM 99's browser. Its README explains each check. Not committed; to rebuild it, run its `build.py` with the folder holding `xas99.py`.

Last run: 2026-12-28 (test build, TI-99/4A), as below. The PICO9918 PRO and F18A rows are from commit 7ae5123, which has three DIV rows fewer; the two V9938 rows from version 0.6, 2026-12-27.

## Steps

1. Test build with the MCP server (`docs/debugging.md`). `ramdisk` `set` `memory` `sams1`, or the SAMS checks are skipped. Settings > Video picks the VDP.
2. `open` the `ti-acid.rpk` from its repository, or start the `.bin` from the FinalGROM 99, then `type` `{WAIT 1500} {READY}2`.
3. On each page `wait_for_text` `PRESS ANY KEY`, read it, and `type` a space with `turbo` false (and `wait` false on the last page, since the summary doesn't scan the keyboard). There are 12 pages, the timing one shown once it's done, then the summary.

## Expected

| | Pass | Fail | Score | Failures |
|---|---|---|---|---|
| Built-in TMS9918A | 211 | 0 | 100% | |
| PICO9918 PRO (pico9918-core); the TMS9918, TMS9918A and PICO9918 failed the same three in 0.6 | 205 | 3 | 99.7% | The three `5S NUMBER` checks |
| F18A | 204 | 4 | 99.2% | The same, and `NO HIT: HIDDEN 5TH` |
| V9938, patched copy (below), 0.6 | 190 | 4 | 97.9% | The three `5S NUMBER` checks, and `REGISTER NUMBER IS 3 BITS` |
| MAME 0.289 (6 speech checks skipped) | 202 | 3 | 87.3% | `RSET CLEARS INT MASK`, `ALL JUMPS VS ALL STATUS`, timing of `DIV` (4090 for 4377) |
| MAME 0.289 `ti99_4ev` (V9938), patched copy, 0.6 | 189 | 5 | 97.4% | The first two, `WRITE FILLS READ BUFFER`, `REGISTER NUMBER IS 3 BITS`, `SPRITE TABLE REG MASKS` |

- Timing page: every row OK. `DIV` 4377, `DIV Q=0` 4815, `DIV Q=>FFFF` 4190, `DIV Q=>8000` 5127, `GROM DATA READ` 2097 (`docs/interrupts.md`). The three `Q=` rows always say OK (tolerance 9999): their expected values are calculated from the same theory as TiMac's, not measured. To compare the other GROM accesses with MAME, replace the rows of `TMTAB` in `acidtest.asm` with `>D0E0,>9802` (address read), `>D802,>9C02` (address write), `>D802,>9C00` (data write) and so on, and run that in both.
- MAME's TMS9900 doesn't clear the interrupt mask on `RSET` (`docs/interrupts.md`).
- pico9918-core sets the sprite number only with a fifth sprite (`docs/console-vdp.md`).
- The scores are with a 1 MB SAMS. Above 1 MB `SAMS REG READS BOTH BYTES` also fails (`1100 1111`, seen at 32 MB), as intended: the registers read back the whole page number, low byte first, as in js99er and Classic99. The test expects the 1 MB card's 8-bit registers, which give the same byte twice; MAME does that at 4 MB too.
- MAME takes `JH` when L> and EQ are both set, which no compare produces.
- F18A: it shows more than four sprites on a line by default, so a fifth one collides.
- V9938: the cartridge hangs at `IDLE WAITS FOR INTERRUPT` on page 3, in MAME too, with a garbled screen. `VDP PORT MIRRORS` writes to >8FFE, the V9938's indirect register port, which turns VDP interrupts off (register 1 gets >5F). To run the rest, rebuild it with >8FFE, >8FFC and >8BFC in `acidtest.asm` changed to >8FF2, >8FF0 and >8BF8, mirrors that reach the usual ports there. Its register numbers have six bits, so `REGISTER NUMBER IS 3 BITS` fails by design.
