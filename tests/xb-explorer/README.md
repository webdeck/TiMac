# BASIC Explorer with Extended BASIC test

Covers the BASIC Explorer in Extended BASIC 1.1: the dialect switch, SUB sections in the listing and Variables, Step Over a CALL, values in the 32K, variable breakpoints across a CALL, the Sprites and Links tabs, and XB without 32K (`docs/basic-explorer.md`, **Extended BASIC**). The TI BASIC steps are in `tests/basic-explorer/`.

Last run: 2026-12-18. steps 0–10 passed; step 11 passed 2026-12-25 on `main` (full-screen control).

## Program

`open` `extended_basic.rpk`, `open_window` `basicExplorer`, then `type` (XB allows no line after the SUBs):

```
 2{READY}10 CALL INIT::DIM C(3),N$(2)::N$(1)="NM"
15 CALL LOAD(8196,63,248)::CALL LOAD(16376,72,69,76,76,79,32,48,0)
20 CALL SPRITE(#1,42,2,100,100,5,5)
30 X=1::CALL FOO(X,"AB")::C(2)=X
40 GOSUB 50::GOTO 30
50 RETURN
100 SUB FOO(Y,Z$)
110 Y=Y+1::Q=7::CALL BAR
120 SUBEND
130 SUB BAR
140 R=3
150 SUBEND
```

## Steps (32K or SuperAMS)

0. Before entering the program, `type` ` 2{READY}10 PRINT "HELLO"{ENTER}`. Expected: the listing shows line 10 at the prompt (no "No BASIC program here"), and the toolbar says "Extended BASIC, program in 32K". `NEW` empties the listing. Repeat with Memory Expansion None: the same, without ", program in 32K".
1. `breakpoints` set `{"kind":16,"address":140}`, then `type` `RUN`. Expected: `state` says `BASIC (Extended BASIC) line 140 … at line start true`. The toolbar shows "Line 140 in SUB BAR" and "Extended BASIC, program in 32K". The listing has sections Main program, SUB FOO, SUB BAR. Variables has Main program (X 2, N$, C), SUB FOO (Q 7, Z$ "AB", Y 2), SUB BAR (R 0), in that order.
2. Stack tab. Expected: two `SUB` rows, `CALL BAR` on top, then `CALL FOO`.
3. Links tab. Expected: `HELLO`, address >3000, entry >3FF8.
4. Sprites tab: set Char to 65 and Color to 7. Expected: `peek` vram 0300 shows `.. .. A1 06`. All seven columns fit at the window's minimum width (940), running and paused; a wider window widens the listing, not the tabs. A moving sprite's row can pass 192 (off screen); its fields still edit (rows 193 and 209 are refused).
5. Compare `ui` `{"window":"basicExplorer","filter":"Row","frames":true}` on the Variables and Sprites tabs (`ui` `press` the tab) paused and running. Expected: the same.
6. `breakpoints` set `{"kind":16,"address":30}`; resume. At line 30 press Step Over. Expected: stops at line 40 (about to run), X is 2. Step Over is disabled on lines without GOSUB or a CALL of a SUB.
7. Set X to 42 in Variables (paused). Expected: its 8 bytes in the 32K read `40 2A`.
8. `breakpoints` set `{"kind":17,"variable":"C(2)","condition":"eq","number":2}`; resume. Expected: `Breakpoint hit: BASIC variable C(2) written by line 30, now 2 (= 2)`, PC >65AE, at line done true.

## Steps (no expansion memory)

9. Settings > Emulator > Memory Expansion None (while running), reopen the cartridge, and type the program without lines 10's `CALL INIT` and 15. Break at line 110. Expected: "Extended BASIC" (no "in 32K"); X 1, Y 1, Q 0 read as numbers; the listing and sections as before.

## Context menu

11. Paused in the main program, right-click `Q` under SUB FOO in Variables and choose **Break on Write…**, then Add. Expected: the sheet says "Break when Q is written"; after resuming, `Breakpoint hit: BASIC variable Q written by line 110, now 7`.

## TI BASIC

10. Choose TI BASIC from the XB menu and run a TI BASIC program with a variable breakpoint. Expected: `BASIC (TI BASIC)`, the hit at >19CC. Also with no cartridge.

## Other Extended BASICs

12. Repeat steps 0, 1, 6 and 8 with `extended_basic_100.rpk`, `extended_basic_28_gem.rpk`, `extended_basic_plus.rpk`, `me_extended_basic.rpk`, `super-xb.rpk`, `rxb_24.rpk` and `rxb2026.rpk` (menu entry 2 in each). Expected: the same, but XB 1.00 stops at >64EE (line start) and >6586 (line done). RXB 2012 and later swallow the first key after they start: type a space first.
13. `extended_basic_100.rpk`: also steps 2, 3, 7, 9 and 10. Expected: the same.
14. Run a two-line loop in `extended_basic_100.rpk`, then `extended_basic.rpk`, then 1.00 again, with the window open. Expected: it shows the running line each time.
15. `xb3.rpk`, menu entry 2, with a line entered. Expected: the window says there's no BASIC program.

16. Stack tab, with and without 32K, in 1.10 and 1.00: `10 FOR I=1 TO 9 STEP 2::FOR J=8 TO -5 STEP -1.5`, `20 A=1::GOSUB 50::A=2`, `30 NEXT J::NEXT I`, `40 GOTO 10`, `50 CALL S(A)`, `60 RETURN`, `70 SUB S(X)`, `80 X=X+1`, `90 SUBEND`; break at 80. Expected, top first: `CALL S, returns to line 50`, `return to line 20`, `J TO -5 STEP -1.5, line 10`, `I TO 9 STEP 2, line 10`.

Run 2026-12-26 (TiMac Test build, MCP tools): steps 12–15 passed, step 7 without 32K only; also RXB 2000, 2012, 2020 and XB 2.5. Step 16 passed in 1.10 and 1.00; with 32K only also in 2.5, 2.8 GEM, Extended BASIC Plus, Mechatronic, Triton Super XB and RXB 2.4, 2000, 2012, 2020 and 2026.
