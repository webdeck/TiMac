# Paste test (99/4, 4A, 4QI)

Pasted keys from power-up, mainly on the TI-99/4: the title screen, the menu, and TI BASIC, with no waits (see **Pasting text** in `docs/input.md`). Before the fix, ` 1` at the title screen left the menu up (the `1` was held under a millisecond), and the menu sometimes picked another entry.

Last run: 2026-12-18 (test build, MCP `type`), all steps passed on the 99/4; step 6 passed on the 4A and 4QI, each typed as soon as the MCP server answered.

## Steps

1. Build the `TiMac` scheme and launch it on the 99/4:
   ```bash
   open -g -a <built TiMac.app> --args -AutomationMenu YES -ConsoleModel ti99_4
   ```
2. At the title screen, `type` (the MCP tool; launch with `-MCPServer YES` too):
   ```
    1{READY}
   ```
   Expected: `TI BASIC READY`.
3. Emulator > Reset Console, then ` 2{READY}`. Expected: the Equation Calculator.
4. With a cartridge inserted (`open -g -a <built TiMac.app> library/carts/LANGUAGE/BASIC/extended_basic.rpk`), Reset Console, then ` 3{READY}`. Expected: Extended BASIC's `* READY *`.
5. Quit, relaunch as in step 1, and type in one go:
   ```
    110 CALL CLEAR
   20 PRINT "A+B=(C*D)/E;<>?:!-$#'"
   30 FOR I=1 TO 3
   40 PRINT I;"ISJKMY CALL"
   50 NEXT I
   LIST
   {READY}RUN
   ```
   Expected: the listing matches, and RUN prints the symbol line, then `1 ISJKMY CALL` to `3 ISJKMY CALL`, and `** DONE **`.
6. Regression on the 4A and 4QI: relaunch with `-ConsoleModel ti99_4a` (then `ti99_4qi`) and type step 5's text as soon as the MCP server answers, with these two lines instead:
   ```
   20 PRINT "A+B=(C*D)/E;<>?:!-$#'[]{{}_|`~\\"
   40 PRINT I;"ISJKMY CALL lower"
   ```
   Expected: the same output, with ``[]{}_|`~\\`` and lower case exact.

   Typing this early checks the wait after a reset (**Right after a reset** in `docs/input.md`): before it, the 4A and 4QI stayed at the title screen.
