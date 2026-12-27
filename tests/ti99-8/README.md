# TI-99/8

`docs/ti99_8.md`. Launch with `-MCPServer YES -AutomationMenu YES`, with `ti99_8.zip` and `ti99_speech.zip` in the ROMs folder. Settings > Emulator > Console: TI-99/8; Settings > Disks: no disk controller, IDE or SCSI card.

1. The title screen says `READY-PRESS ANY KEY TO BEGIN` and `3.0`. `type` a space. Expected: a menu with `[A]` TI EXTENDED BASIC II, `[B]` P-SYSTEM and `[C]` SET SPEED. `C` offers three speeds; `B`, after a reset, clears the screen and ends with `unit 4 then type <space>`.
2. `A`, then `wait_for_text` `Ready`. Expected: `62457 Bytes free`. `type` a program with `PRINT I;SQR(I);"aBc"` in a loop, and an INPUT: every line lists as typed, and it runs. ``PRINT "!@#$%^&*()_+=-[]/?;:,.<>|~"`` prints all of them.
3. `{ALPHA OFF}print "aBc"` prints aBc, `{ALPHA ON}` ABC. `10 GOTO 10`, `RUN`, `{FCTN+4}`: `Breakpoint in 10`, with ALPHA LOCK on and off.
4. `CALL SAY("HELLO")`: `speech` `state` shows the last Speak at >351A (HELLO).
5. A program printing `CALL JOYST(1,X,Y)`, `CALL JOYST(2,A,B)` and `CALL KEY(1,K,S)`: `joystick` up, right and fire on 1 give 4, 4 and 18; down and left on 2 give -4 and -4.
6. Open `parsec.rpk`. Expected: `[D] FOR PARSEC`; `D`, then `Q` twice starts the game (SPACE isn't seen, `docs/ti99_8.md`).
7. >8379 grows by 60 a second. Pause, `save_state`, `step` 900, `load_state`: `state` is the same but for the scans a second and the last instruction.
8. Timing: `xas99.py -R -b timing.a99 -o timing.bin`. Pause, `poke` it at >8500, set WP to >8480 and PC to >8500 in the CPU Explorer, and count (`cycles`) between each pair of `MOV R4,@>87FE`, divided by 256. Expected: `timing.lua`'s figures in MAME, but for the four in the doc.
9. The Geneve 9640 still boots MDOS and lists a directory, and `tools/tms9995-check/run.sh` passes: they share `ComputerBoard`.

## BASIC Explorer

`docs/basic-explorer.md`, **Extended BASIC II**. TIPI off. Window open (`open_window` `basicExplorer`), then `A` and type:

```
10 OPTION BASE 1::INTEGER I,J::DIM A(2,2),N$(2)
20 N$(2)="HELLO"::X=1.5::J=-7
30 FOR I=1 TO 3::GOSUB 100
40 CALL S(N$(),X,A(,))
50 NEXT I
60 PRINT X;J::CALL SPRITE(#32,65,7,50,60,3,-4)
70 GOTO 20
100 J=J+1
110 RETURN
120 SUB S(P$(),K,B(,))
130 K=K+1::B(2,1)=K
140 CALL T(P$(2))
150 SUBEND
160 SUB T(Z$)
170 Q=5
180 SUBEND
```

10. Before RUN. Expected: "Extended BASIC II", "No program running", the listing in three sections. After `BREAK 130` line 130 is still listed.
11. BASIC line breakpoint at 170, RUN. Expected: X 2.5, J -6, I 1; in SUB S `P$`, K 2.5 and `B`; in SUB T Q 0 and Z$ "HELLO"; OPTION BASE 1. Stack: SUB T (line 140), SUB S (line 40), FOR I TO 3 STEP 1.
12. Breakpoint at 100: the stack's top is GOSUB, line 30. At 40: Step Over goes to 50; Step Line from 40 goes to 130.
13. Edit X, J and Z$ (same length) while paused. Expected: line 130 adds 1 to the X you set.
14. BASIC variable breakpoints on X (written by line 130), J = -5 (100), `N$(2)` (20), `A(2,1)` and `A` (130) and I (50).
15. Sprites: #32, 65, 7, moving; color 300 is refused, 16 taken.
16. Pause 60 times at random while it runs. Expected: `state` always says running, with a line. Then FCTN-4, LIST and NEW: not running.
17. Title screen, and `parsec.rpk`: "No BASIC program here".
18. HX5102 with a folder disk: open two files for output and stop. Expected: Files lists both; after CLOSE of the first, only the other.

MAME: `mame ti99_8 -autoboot_script timing.lua -autoboot_delay 0`, in this folder.

Last run: steps 1–9 2026-12-24, 10–18 2026-12-26, passed.
