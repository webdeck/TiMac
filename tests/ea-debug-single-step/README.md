# E/A DEBUG and the single-step debugger board

Runs the Editor/Assembler disk's DEBUG program on a two-instruction loop, checks its `XOP 1` breakpoints, the LOAD break-in, and the single-step debugger board (`TMS9900CPU.singleStepBoard`, see `docs/interrupts.md`).

Last run: 2026-12-11, all steps passed (the MCP `single_step_board` field from a fresh `claude -p` client; the checkbox and its tooltip by hand).

## Setup

1. Launch with `-MCPServer YES -AutomationMenu YES`; grant `carts` and `disks`.
2. `open` `editor_assembler.rpk`, then `EDITASMA.DSK` (DSK1).
3. `type` `" 2{READY}3{READY}DSK1.DEBUG{ENTER}{READY}{ENTER}{READY}DEBUG{ENTER}{READY}"`. `read_screen` shows `*** 99/4 DEBUGGER ***`. DEBUG sets the LOAD vector at >FFFC (WP >A02E, PC >B0A2) and `B @>B272` at >FFF8 (the XOP 1 entry).
4. `pause`, `poke` >E000 `05 80 10 FE` (`INC R0` / `JMP $-2`), `resume`.
5. `type` `"RE100{SPACE}E000{SPACE}{ENTER}{READY}"`: WP >E100, PC >E000. Note R0 with `peek` >E100.

## Single-step

6. `load_interrupt` with `single_step_board` true (or check Settings > Emulator > Single-step debugger board).
7. `type` `"E{ENTER}{READY}R{SPACE}{SPACE}{SPACE}{READY}"`: DEBUG's banner comes back, P=E002, R0 is 1 higher.
8. Repeat: P=E000 and R0 unchanged (the JMP), then P=E002 and R0 1 higher again.

## Breakpoints (board off)

9. `load_interrupt` with `single_step_board` false.
10. With P=E002: `BE000{ENTER}{READY}E{ENTER}{READY}` shows `B E100 E000 8000`; `BE002{ENTER}{READY}E{ENTER}{READY}` shows `B E100 E002 8000` and R0 is 1 higher. `peek` >E000 shows the original `05 80 10 FE` after each hit.

## LOAD break-in

11. `type` `E{ENTER}` (no breakpoint: the loop runs freely, R0 races), then `load_interrupt`. `state` shows R0 at >E100 no longer changing; `R{SPACE}{SPACE}{SPACE}` shows P=E000 or E002.

## Console ROM

12. Board on. `type` `"RE100{SPACE}0024{SPACE}{ENTER}{READY}"`, then `E{ENTER}{READY}R{SPACE}{SPACE}{SPACE}{READY}` five times: P goes >0028, >002C, >0030, >0034, >005C (four `LI`s and a `JMP`). `peek` >E100 shows R0 >0020, R13 >9800, R14 >0100, R15 >8C02.

## Setting

13. Board on with no debugger loaded (title screen): >8379 still grows about 60 a second, and E/A loads and runs DEBUG normally.
14. Quit and relaunch: `state` shows `Single-step board true`. Turn it off with the Settings > Emulator checkbox: `state` shows false, and `E` runs the loop freely.
