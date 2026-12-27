# Saved states

Save and restore the whole machine (`docs/save-state.md`). Launch with `-MCPServer YES -AutomationMenu YES`, then `open -g -a <app> <folder>` to grant a folder for the files (for example `build/states`, git-ignored).

## 1. Round trip, step compare

1. Load any program and let it run. `pause`, then `save_state s1`.
2. `state` and `screenshot`: note PC/WP/ST, >8379, the screen.
3. `step` 1000, `state` again (note it).
4. `load_state s1`. Expected: `state` and `screenshot` match step 2.
5. `step` 1000. Expected: matches step 3 exactly.

## 2. F18A unlock (PICO9918 PRO)

1. Settings > Video: PICO9918 PRO. Run GLASSWORK (steps in `docs/debugging.md`) into its demo. `pause`, `save_state s1`.
2. `reset`, `load_state s1`. Expected: the same PC/WP/ST, VDP registers and screen; `resume` keeps the F18A graphics. The PICO splash shows briefly (known), and `screenshot` is 552 pixels wide while it does. Saved mid-scroll, compare the pictures after a `step` on both sides.
3. Quit, relaunch, `load_state s1` cold. Expected: same as step 2.

## 3. Built-in VDP

1. Settings > Video: TMS9918A (built-in). Parsec mid-game, `pause`, `save_state parsec`.
2. Restore. Expected: exact screen, play and sound continue.

## 4. Missing media

1. Mount a disk copy in DSK1, `pause`, `save_state s2`. Delete the copy.
2. `load_state s2`. Expected: the reply lists the disk as missing; DSK1 is empty; everything else restored.

## 5. Settings come back

1. Save with one console/VDP/SAMS setup, change Settings, restore. Expected: Settings shows the saved setup again.
2. Without `-ConsoleModel`: choose TI-99/4QI in Settings, type an XB program, save, choose TI-99/4A, restore. Expected: a 4QI again, and `RUN` works.
3. Launch with `-ConsoleModel ti99_4a`, so the console can't change (as when its ROMs are missing), and `load_state` step 2's file. Expected: "it starts as the TI-99/4A", then a title screen that takes keys; Extended BASIC runs.

## 6. Without automation (by hand)

1. Launch normally, pause, Emulator > Save State…, then Restore State…. Expected: a confirmation ("Restore the state in …?"); Cancel changes nothing.
2. Double-click the `.tistate` in Finder while paused: same confirmation. While running: an alert to pause first.

## 7. SuperAMS paging

1. SAMS 8 MB. In XB: `CALL INIT`, then `poke` a routine at >2600 (and a `SAMS` entry in the DEF table at >3FF8, >2004 = >3FF8) that turns on mapping mode, maps page >405 at >3000 (word >0504 to >4006) and writes >5A4D there; `CALL LINK("SAMS")`.
2. `save_state sams`, `reset` (>3000 is ordinary RAM again), `load_state sams`. Expected: `peek` >3000 shows 5A 4D; the file has mapping on and register 3 = page >405; `PRINT 6*7` still works.

## 8. FinalGROM 99 images

Each: save while it runs, `step` 1000, `remove_cartridge`, `load_state`, `step` 1000. Expected: the same registers and scratchpad, and it keeps running.
1. A banked image (GAMES > BCW 2D, 512 KB), from a cold launch too.
2. A large image read from the file (VIDEOS > BADAPPLE8, over 8 MB).
3. A prepared image (CINFRAME > CINFRAME.GCS).

## 9. Disk controller mid-command

1. Blank SSSD disk in DSK1. XB program: write 60 FIXED 80 records to `DSK1.T`, read them back, `PRINT "TOTAL";S` (1830).
2. `RUN`, pause until the saved file shows the controller busy (HDC9234 live state with a finite time, or FD1771 `mainState` ≠ 0), `save_state`.
3. `step` 1000, `reset`, `load_state`, `step` 1000: same registers. `resume`: TOTAL 1830.
4. Both with the Myarc HFDC and the TI Disk Controller.

## 10. Tape mid-recording

1. Tapes > CS1 > Insert Blank Tape…, XB `SAVE CS1`, Record, pause 4 s into RECORDING, `save_state tape`, `reset`, `load_state tape`.
2. Expected: a warning that the tape changed (the reset stopped the motor, which wrote the recording); `resume` finishes the recording, and CHECK TAPE says DATA OK.

## 11. Paste during restore

1. `pause`, `type` with `wait` false (the paste can't finish), `load_state`. Expected: Pasting and Turbo are off afterwards (restore ends the paste).

Done: 1–4, 2.3 (cold launch), 6, 7–11. 5 partly (console/VDP came back).

Finder double-click itself wasn't checked: with the test build in a temporary folder, Finder says no app opens `.tistate`, because LaunchServices doesn't use apps there and other TiMac builds with the same bundle ID lack the type. `open -a <build> file.tistate` (the same open-document event) shows the confirmation, or the pause-first alert while running. The Open and Save panels open (filtered to `.tistate`; the Save name is the cartridge's), but run out of process, so background tools can't pick a file in them.

Run 2026-12-18 (TiMac Test build, MCP tools): parts 1, 4, 5 (settings through the p-code card test) and 11 passed; the rest not rerun.
