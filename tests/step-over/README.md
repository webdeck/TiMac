# Step Over test

A hand-assembled TMS9900 program with one call per return pattern Step Over must follow (`ReturnTracker`, see **Step Over** in `docs/breakpoints.md`). `make_call_load.py` holds the program, annotated, and prints the Extended BASIC lines that load it.

Last run: 2026-12-18 (test build, all through the MCP tools), all 12 cases and the breakpoint check passed.

## Cases

Each stop is the PC after Step Over, with WP = >3100.

| Case | At | Call | Return pattern | Stops at |
|---|---|---|---|---|
| T1 | >300C | BL | `RT` | >3010 |
| T2 | >3010 | BL + 2 DATA | `MOV *R11+,R0` twice, `RT` | >3018 |
| T3 | >3018 | BL | `MOV R11,R12`, `B *R12` | >301C |
| T4 | >301C | BL | push R11 (`DECT R10; MOV R11,*R10`), nested `BL` whose `RT` must not stop, pop, `RT` | >3020 |
| T5 | >3020 | BL | `MOV R11,@>3300`, R11 overwritten by a `BL`, `MOV @>3300,R12`, `B *R12` | >3024 |
| T6 | >3024 | BL + DATA | `B @2(R11)` | >302A |
| T7 | >302A | BL | hard-coded `B @>302E` (the return-address fallback) | >302E |
| T8 | >302E | BLWP | `RTWP` | >3032 |
| T9 | >3032 | BLWP + DATA | `MOV *R14+,R0`, `RTWP` | >3038 |
| T10 | >3038 | BLWP | `LIMI 2` and a ~110 ms loop, so the ISR's `RTWP`s run inside | >303C |
| T11 | >303C | XOP 1 | `B @>30B0` to an `RTWP` | >303E |
| T12 | >3042 | BL | same loop with interrupts on (after `LIMI 2` at >303E): the ISR's own BL/RT must not stop | >3046, not in the ISR |

T11 relies on the console ROM's XOP 1 vector at >0044 (WP >FFD8, PC >FFF8, in expansion RAM). If a ROM set differs, skip T11.

## Steps

1. Build the `TiMac` scheme and launch it with Extended BASIC:
   `open -g -a <built TiMac.app> library/carts/LANGUAGE/BASIC/extended_basic.rpk --args -AutomationMenu YES`
2. Type ` 2{READY}`, then the output of `python3 tests/step-over/make_call_load.py`, then `{READY}`, with the MCP `type` tool. These are immediate-mode lines, so no XB program sits in high memory where the XOP workspace (>FFD8–>FFFF) is.
3. `open_window` `cpuExplorer` and `pause`. Set PC to `3000` and ST to `0000` with `ui` `set` (`ui` `{"window":"cpuExplorer","filter":"TextField"}` lists the fields: ST, PC, WP).
4. `ui` `press` Step 3 times (LWPI, LI, LIMI; `label` `Step`, `role` `Button`): Step Over stays `[disabled]`, then turns on with the BL at >300C next.
5. `ui` `press` Step Over once per case, T1 to T11, checking the PC (`state` `lines` `["PC "]`) against the table above and WP >3100. Before T12, Step once for the `LIMI 2`. T10 and T12 take about 0.1 s, so capture again if the CPU still shows running. If a case runs on with no stop, it failed; Pause.
6. **Breakpoint during a step-over.** Set PC to `3060`, `open_window` `breakpoints`, `ui` `press` Add (PC breakpoint at >3060, starts off) and press its row's CheckBox. Close the window, set PC to `300C`, and Step Over: it stops at >3060 (the subroutine's entry isn't skipped). Resume: it must not stop at >3010. It next stops at >3060 again from T4's nested BL at >3070.
7. Remove the breakpoint (`ui` `select` its row, `press` Remove; it's saved in Settings).

## Not covered

- Pausing during a step-over (the same exit-block line as step 6 clears it). The routines return too fast to pause from the automation tools.
- A return address saved with two MOVBs (a documented limit).
