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

MAME: `mame ti99_8 -autoboot_script timing.lua -autoboot_delay 0`, in this folder.

Last run: 2026-12-24, passed.
