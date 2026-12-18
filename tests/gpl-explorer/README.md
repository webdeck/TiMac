# GPL Explorer test

Covers the GPL Explorer's display, Step, Step Over, the GPL PC breakpoint and the MCP `state` line (`docs/gpl-explorer.md`). Addresses are the 99/4A console GROMs.

Last run: 2026-12-05, all steps passed. Step 6 works in the background: `ui` `set` on each field (`{"window":"gplExplorer","filter":"TextField"}` lists them), which types the value and presses Return.

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES`, no cartridge. `open_window` `gplExplorer`.
2. At the title screen, `state`: a `GPL PC` line with a GPL PC in >01AF–>01B2 that changes between calls. The window's GPL PC changes while running.
3. `breakpoints` set `{"breakpoints":[{"kind":13,"address":433}]}` (>01B1). Expected: the CPU stops, the hit is "GPL PC reached >01B1", `state` shows PC >0078 and `at fetch true`, the window's At Fetch light is green and the current line is `01B1 03 SCAN`.
4. Clear the breakpoints (`set {}`). Click Step three times. Expected: >01B2 `BR >01AF`, >01AF `RAND >FF`, >01B1 `SCAN`; each time the previous line is the one before.
5. Set a GPL PC breakpoint at >00B5 (181), then `reset`. Expected: stops at `00B5 06 03 CE CALL >03CE`, SUBSTK >7E, Step Over enabled. Click Step Over. Expected: GPL PC >00B8 (`CLR RAM(>00)`), the previous line `RTN` at >03D5, SUBSTK >7E.
6. Paused at the >01B1 fetch (step 3), type `20` into STATUS and press Return. Expected: COND lights, `peek` >837C shows >20. Type `A1` into DATSTK and `80` into SUBSTK: `peek` >8372 shows `A1 80`, and the stacks redraw. Type `01AF` into GPL PC: the current line is `01AF 02 FF RAND >FF`; Step runs it (RANDOM at >8378 changes) and stops at >01B1. Restore with `poke` >8372 `FE 7E` and >837C `00`.
7. Paused, type `-1.5E10` into FAC's number field: `peek` >834A shows `BA FF 32 00 00 00 00 00`. Type `3.14159265358979` into ARG's: >835C shows `40 03 0E 0F 5C 41 23 5A` and the field `3.14159265359`. Type `abc` into FAC: nothing changes. Resume: the FAC and ARG rows don't move.
8. Type ` 1{READY}` (TI BASIC), `pause`, Step a few times: the input loop around >2A5C (`SCAN`, `BS >2A78`), with return addresses on the subroutine stack.
9. Clear the breakpoints and `resume`. While running, the subroutine stack goes between one and two lines; the window and the rows below it don't move.
