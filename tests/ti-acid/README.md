# TI-ACID

Wavemotion's emulator test cartridge, version 0.6 (github.com/wavemotion-dave/ti-acid, commit 5af3f05): `carts/TOOLS/TEST/ti-acid.rpk`, or `FinalGROM99/TOOLS/TEST/TI-ACID8.bin` from the FinalGROM 99's browser. Its README explains each check. Not committed; to rebuild it, run its `build.py` with the folder holding `xas99.py`.

Last run: 2026-12-27 (test build, TI-99/4A), as below.

## Steps

1. Test build with the MCP server (`CLAUDE.md`). `ramdisk` `set` `memory` `sams1`, or the SAMS checks are skipped. Settings > Video picks the VDP.
2. `open` the `.rpk`, then `type` `{WAIT 1500} {READY}2`.
3. On each page `wait_for_text` `PRESS ANY KEY`, read it, and `type` a space with `turbo` false (and `wait` false on page 11, since the summary doesn't scan the keyboard). There are 11 pages, then the summary.

## Expected

| | Pass | Fail | Score | Failures |
|---|---|---|---|---|
| Built-in TMS9918A | 194 | 0 | 100% | |
| TMS9918, TMS9918A, PICO9918, PICO9918 PRO (pico9918-core) | 191 | 3 | 98.4% | The three `5S NUMBER` checks |
| F18A | 190 | 4 | 97.9% | The same, and `NO HIT: HIDDEN 5TH` |
| MAME 0.289 | 192 | 2 | 98.9% | `RSET CLEARS INT MASK`, `ALL JUMPS VS ALL STATUS` |

- MAME's TMS9900 doesn't clear the interrupt mask on `RSET` (`docs/interrupts.md`).
- pico9918-core sets the sprite number only with a fifth sprite (`docs/console-vdp.md`).
- MAME takes `JH` when L> and EQ are both set, which no compare produces.
- F18A: it shows more than four sprites on a line by default, so a fifth one collides.
