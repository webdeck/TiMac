# TI-ACID

Wavemotion's emulator test cartridge, version 0.8 (github.com/wavemotion-dave/ti-acid, commit a67d711): `library/FinalGROM99/Tools/Test/TI-ACID8.bin`, from the FinalGROM 99's browser. Its README explains each check. Not committed; to rebuild it, run its `build.py` with the folder holding `xas99.py`.

Last run: 2026-12-29 (test build, TI-99/4A), as below. The author reports that a real console with a real SAMS passes all 206.

## Steps

1. Test build with the MCP server (`docs/debugging.md`). `ramdisk` `set` `memory` `sams1`, or the SAMS checks are skipped. Settings > Video picks the VDP.
2. `open` the `ti-acid.rpk` from its repository, or start the `.bin` from the FinalGROM 99, then `type` `{WAIT 1500} {READY}2`.
3. On each page `wait_for_text` `PRESS ANY KEY`, read it, and `type` a space with `turbo` false (and `wait` false on the last page, since the summary doesn't scan the keyboard). There are 12 pages, the timing one shown once it's done, then the summary.

## Expected

| | Pass | Fail | Score | Failures |
|---|---|---|---|---|
| Built-in TMS9918A | 206 | 0 | 9900 (100%) | |
| TMS9918, TMS9918A, PICO9918, PICO9918 PRO (pico9918-core) | 206 | 0 | 9900 (100%) | |
| F18A | 202 | 4 | 9820 (99%) | The three `5S NUMBER` checks, and `NO HIT: HIDDEN 5TH` |
| V9938, patched copy (below) | 205 | 1 | 9890 (99%) | `REGISTER NUMBER IS 3 BITS` |
| MAME 0.289 (6 speech checks skipped) | 197 | 3 | 9440 (95%) | `RSET CLEARS INT MASK`, `ALL JUMPS VS ALL STATUS`, timing of `DIV` (4090 for 4377) |
| MAME 0.289 `ti99_4ev` (V9938), patched copy | 200 | 6 | 9330 (94%) | The same three, `WRITE FILLS READ BUFFER`, `REGISTER NUMBER IS 3 BITS`, `SPRITE TABLE REG MASKS` |

- Timing page: every row OK. `DIV` 4377, `GROM DATA READ` 2097 (`docs/interrupts.md`). To compare the other GROM accesses with MAME, replace the rows of `TMTAB` in `acidtest.asm` with `>D0E0,>9802` (address read), `>D802,>9C02` (address write), `>D802,>9C00` (data write) and so on, and run that in both.
- MAME's TMS9900 doesn't clear the interrupt mask on `RSET` (`docs/interrupts.md`).
- pico9918-core sets the sprite number without a fifth sprite since v2.0.0-alpha3, but not on an F18A, or with More than 4 sprites on (`docs/console-vdp.md`).
- The scores are with a 1 MB SAMS, and the same at 32 MB on the built-in VDP. 0.7's `SAMS REG READS BOTH BYTES`, which failed above 1 MB, was removed as a quirk of the original card.
- MAME takes `JH` when L> and EQ are both set, which no compare produces.
- F18A: it shows more than four sprites on a line by default, so a fifth one collides.
- V9938: the cartridge hangs at `IDLE WAITS FOR INTERRUPT` on page 3, in MAME too, with a garbled screen. `VDP PORT MIRRORS` writes to >8FFE, the V9938's indirect register port, which turns VDP interrupts off (register 1 gets >5F). To run the rest, rebuild it with >8FFE, >8FFC and >8BFC in `acidtest.asm` changed to >8FF2, >8FF0 and >8BF8 (or change those four words in the `.bin`, at >430C, >4314, >431C and >4332), mirrors that reach the usual ports there. Its register numbers have six bits, so `REGISTER NUMBER IS 3 BITS` fails by design.
