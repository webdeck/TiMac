# E/A DEBUG and the single-step debugger board

Runs the Editor/Assembler disk's DEBUG program on a two-instruction loop, checks its `XOP 1` breakpoints, the LOAD break-in, and the single-step debugger board (`TMS9900CPU.singleStepBoard`, see `docs/interrupts.md`).

Last run: 2026-12-11, after `S` became the step command. TI-99/4A: steps 1–11, 13 and 14 passed, plus `S` and `E` both running freely with the board off. 99/4QI and 99/4 (step 17): steps 4–10, 13 and 14 passed. Steps 12, 15 and 16 passed on the earlier run; that code is unchanged.

## Setup

1. Launch with `-MCPServer YES -AutomationMenu YES`; grant `carts` and `disks`.
2. `open` `editor_assembler.rpk`, then `EDITASMA.DSK` (DSK1).
3. `type` `" 2{READY}3{READY}DSK1.DEBUG{ENTER}{READY}{ENTER}{READY}DEBUG{ENTER}{READY}"`. `read_screen` shows `*** 99/4 DEBUGGER ***`. DEBUG sets the LOAD vector at >FFFC (WP >A02E, PC >B0A2) and `B @>B272` at >FFF8 (the XOP 1 entry).
4. `pause`, `poke` >E000 `05 80 10 FE` (`INC R0` / `JMP $-2`), `resume`.
5. `type` `"RE100{SPACE}E000{SPACE}{ENTER}{READY}"`: WP >E100, PC >E000. Note R0 with `peek` >E100.

## Single-step

6. `load_interrupt` with `single_step_board` true (or check Settings > Emulator > Single-step debugger board).
7. `cru` `record` (`hideConsole`), `type` `"S{ENTER}{READY}"`: DEBUG shows `E100 E002 C000` (WP, PC, ST), R0 is 1 higher, and the `cru` `log` shows `PC >B09E SBO R12 >13C0`.
8. `S` twice more: P=E000 and R0 unchanged (the JMP), then P=E002 and R0 1 higher again.
9. `S5{ENTER}{READY}` from P=E002: P=E000, R0 2 higher.
10. `E{ENTER}` with the board still on: the loop runs freely (two `peek`s of >E100 differ by hundreds). `load_interrupt` breaks back in.

## Breakpoints (board off)

11. `load_interrupt` with `single_step_board` false.
12. With P=E002: `BE000{ENTER}{READY}E{ENTER}{READY}` shows `B E100 E000 8000`; `BE002{ENTER}{READY}E{ENTER}{READY}` shows `B E100 E002 8000` and R0 is 1 higher. `peek` >E000 shows the original `05 80 10 FE` after each hit.

## LOAD break-in

13. `type` `E{ENTER}` (no breakpoint: the loop runs freely, R0 races), then `load_interrupt`. `state` shows R0 at >E100 no longer changing; `R{SPACE}{SPACE}{SPACE}` shows P=E000 or E002.

## Console ROM

14. Board on. `type` `"RE100{SPACE}0024{SPACE}{ENTER}{READY}"`, then `S{ENTER}{READY}` five times: P goes >0028, >002C, >0030, >0034, >005C (four `LI`s and a `JMP`). `peek` >E100 shows R0 >0020, R13 >9800, R14 >0100, R15 >8C02.

## Setting

15. Board on with no debugger loaded (title screen): >8379 still grows about 60 a second, and E/A loads and runs DEBUG normally.
16. Quit and relaunch: `state` shows `Single-step board true`. Turn it off with the Settings > Emulator checkbox: `state` shows false, and `E` runs the loop freely.

## Other consoles

17. Settings > Emulator > Console: TI-99/4QI, then TI-99/4. On the 99/4, Editor/Assembler is menu choice 3 (2 is the Equation Calculator): `type` `" 3{READY}3{READY}…"`. Steps 4–10 and 13 behave the same. Step 14 on the 99/4QI matches the 4A; the 99/4's ROM differs: P goes >0060, >0064, >006A, >0070, >0074 (the `JMP` at >0024, two `MOVB`s, `SZCB`, `LIMI 2`, after which ST is >2002).
