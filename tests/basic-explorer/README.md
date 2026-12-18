# TI BASIC Explorer test

Covers the TI BASIC Explorer's listing, variables, stack, pointers, open files (PABs), Step Line, Step Over, editing, the BASIC line and variable write breakpoints, and the MCP `state` line (`docs/basic-explorer.md`).

Last run: 2026-12-06, all steps passed. Step 11 (the **Break on Write…** context menu) needs full-screen computer use: context menus can't be opened in the background, and the MCP `ui` and `menu` tools don't reach them. The line done return (step 6's note, step 8) and the running test (step 1) were also run on the 99/4: >19F6, NEXT's next line, the last line, and running false at the prompt and after BREAK. `tools/basic-reader-check/run.sh` checks the reader, the line start and line done searches, and every condition without the app.

In `type`, `{FCTN+4}` is CLEAR (BREAK). Typing waits for keyboard scans, so `resume` before a `type` when paused.

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES`, no cartridge, console TI-99/4A. `open_window` `basicExplorer`. Expected: "No BASIC program here…".
   - In TI BASIC, enter `10 X=X+1` / `20 GOTO 10` and `pause` at the prompt. Expected: `state` says `running false`, the window says "No program running", and Play, Step Line and Step Over are disabled. `RUN`: Pause is enabled; pause with it: Play and Step Line are enabled. After BREAK (FCTN+4, SHIFT+C on the 99/4), paused: disabled again.
   - Layout: with an array expanded, `ui` `{"window":"basicExplorer","filter":"Row","frames":true}` running and paused: the Variables rows' frames are identical (`docs/ui.md`).
2. `type` ` 1{READY}` then the program below, without `RUN`. Expected: the listing shows every line; no current line.
   ```
   10 DIM A(5)
   20 A$="HELLO"
   30 FOR I=1 TO 10
   40 X=X+2
   50 A(3)=I
   60 GOSUB 100
   70 A$="AB"
   80 A$="AB"
   90 NEXT I
   95 GOTO 30
   100 A(5)=0
   110 RETURN
   ```
3. Click the circle beside 60: a red dot, and a "BASIC line" row with Address 60 in the Breakpoints window. `type` `RUN{ENTER}`. Expected: stops; `state` shows `BASIC line 60  running true  at line start true` and `Breakpoint hit: BASIC line 60 reached`; line 60 highlighted. Variables: A (expands to A(0)–A(5), A(3) = 1), A$ "HELLO", I 1, X 2. Stack: GOSUB is absent, the FOR entries (limit 10, step 1, I).
4. Step Over is enabled only on line 60 (GOSUB) and greyed on the others. Click Step Over: line 70, the subroutine's lines ran (A(5) still 0). Click Step Line: line 80. Step Line into a GOSUB from line 60 lands on 100, and the Stack tab shows the GOSUB entry above the FOR.
5. Paused, type `100` into X and press Return, resume and pause: X is 102 or more. Type `ZQ` into A$ (when it is "AB"): it shows ZQ. Type `LONGER`: refused, unchanged.
6. Clear the breakpoints. Set each kind 17 breakpoint with `breakpoints` set, `resume`, read `state`, then `FCTN+4` and `RUN` again:

   | Breakpoint | Expected hit |
   |---|---|
   | `{"kind":17,"variable":"I","condition":"any"}` | I written, now 1 |
   | `I`, `eq`, `number` 5 | now 5 |
   | `I`, `ne` 1 | now 2 |
   | `I`, `lt` 3 | now 1 |
   | `I`, `le` 3 | now 1 |
   | `X`, `gt` 6 | now 8 |
   | `X`, `ge` 6 | now 6 |
   | `I`, `range`, low 3, high 6, both exclusive | now 4 |
   | `I`, `range`, low 3, high 6, both inclusive | now 3 |
   | `A(3)`, `any` | now 1 |
   | `A`, `eq` 0 | A(5) written by line 100 |
   | `A$`, `any`, resumed twice | written by line 70, then by line 80 (same value) |
   | `A$`, `eq`, `text` "AB" | now "AB" |
   | `A$`, `ne`, `text` "HELLO" | now "AB" |
   | any of these with `"isEnabled":false` | no stop |

   Each hit has `state` PC >19CC and `at line done true`; the window highlights the line that runs next with "(runs next)". After the hit from NEXT (line 90), that is line 30's successor 40, not the FOR line.

7. Disk: with a blank disk in DSK1, run `10 OPEN #1:"DSK1.PABTST",OUTPUT` / `20 GOTO 20`, pause. Expected, Files tab: PAB #1 `DSK1.PABTST`, record length 80, flags >12; the Pointers tab has the pointer table, all 16 rows with no scroll bar, even with the window at its smallest. With no file open, the Files table is empty but stays (headers shown); so does the Stack table between GOSUBs. Pausing inside the disk DSR shows "not active": it borrows >8360–>837F.
8. Last line: `NEW`, `10 X=7`, a kind 17 `X` `any` breakpoint, `RUN`. Expected: stops at >19CC, "X written by line 10, now 7", the window says "Last line done: the program ends"; resume prints `** DONE **`.
9. Breakpoints window: kind 16 shows the line number in decimal, kind 17 the variable name and a condition link; the link opens the condition popover, and editing it changes the row's text.
10. Settings > Emulator > Console TI-99/4QI, then TI-99/4 (the reset that switching does must happen while running, or the CPU stays paused at the reset entry with a white screen). On each, `10 X=0` / `20 X=X+1` / `30 GOSUB 100` / `40 GOTO 20` / `100 RETURN`, a line breakpoint at 20, RUN. Expected: stops at 20 (the 99/4's line start is >19BA, the others' >1990); Step Over greyed on 20 and 40, enabled on 30, and 30 → 40; a `range` breakpoint `5 < X <= 8` hits at 6. Set the console back to TI-99/4A.
11. Full-screen control, paused in a program: right-click X in Variables, **Break on Write…**. Expected: a sheet "Break when X is written", condition Any write. Choose Range: `low < x < high` with the `x` visible and the sheet as wide as the row. Enter 3 and 6, set the low bound to `<=`, Add: the Breakpoints window has "BASIC variable write", X, `3 <= x < 6`, On. Remove other breakpoints and resume: "X written by line …, now 3 (3 <= x < 6)". Clicking that condition in the Breakpoints window opens the same editor in a popover, also with the `x`.
12. OPTION BASE: run `10 OPTION BASE 1` / `20 DIM A(3)` / `30 X=X+1` / `40 GOTO 30` and stop at line 30. Expected: the Variables tab shows "array (1 TO 3)" and, below the list, "OPTION BASE 1" with a tooltip explaining it.
