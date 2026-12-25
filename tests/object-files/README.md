# E/A programs straight into memory

Loads Editor/Assembler option 3 object files and option 5 programs with `load_object`, Finder and the Disk Explorer, and compares with the Editor/Assembler's own loader. See `docs/object-files.md`. The linker's own checks (relocation, REF chains, damaged files, chains) run without the app: `tools/object-loader-check/run.sh`.

Last run: 2026-12-22. passed on the 4A, 4QI and 99/4.

## Setup

1. `tests/object-files/make-files.sh <xdt99>/xas99.py <folder>` (outside the repo).
2. Launch the test app with `-MCPServer YES -AutomationMenu YES`; grant `<folder>`, then `carts` and `disks`. `open` `editor_assembler.rpk`, and `<folder>` as DSK1 (`drive`).

## Option 3 (`load_object`, full paths)

3. `hello.obj` from the title screen, and again from a running TI BASIC program: `HELLO FROM TIMAC!` on a blank blue screen; >8379 grows 60 a second. `hellocomp.obj` (compressed) does the same.
4. `caller.obj` and `sub.obj` together: the word at >A900 keeps changing. `caller.obj` alone: error naming SUB.
5. `noentry.obj`: loaded, not started. With `start` `HELLO` or `>A000`: started. `start` `NOPE` or `>6000`: error.
6. `gpl.obj`: beeps through GPLLNK, then shows each key typed at the top left (KSCAN, VSBW).
7. `FIVE` as a PROGRAM file on a disk image in DSK1 (`xdm99.py five.dsk -X SSSD`, then `-a FIVE -f PROGRAM`; from the folder it is DIS/FIX 128, which LOAD refuses with error 7). `dsr.obj`: reads DSK1.FIVE with DSRLNK. `state` shows R7 >C000 (no error), and VRAM >1100 starts `00 00 00 22 A0 00`.
8. `ret.obj`: returns to the Editor/Assembler, `PRESS ENTER TO CONTINUE`.
9. `reset`, `type` `" 2{READY}"`, `noentry.obj` with `run` false, `type` `"4{READY}HELLO{ENTER}"`: the Editor/Assembler's RUN finds it. `reset`, `type` `" 1{READY}"`, `hello.obj` with `run` false, `CALL LINK("HELLO")`: runs.
10. `pause`, `hello.obj`: `state` shows PC >A000, WP >20BA. `step` moves to >A004; `resume` runs it.

## Option 5

11. `FIVE`, `GAME`, then `GAMF`: >B000 keeps changing each time. `GAME` and `GAMF` both load >A000 and >A00C and start at >A000.
12. `FIVE` with `ret.obj`: refused. `hello.a99`: refused.

## Against TI's loader

13. Breakpoint at PC >A000. `type` `" 2{READY}3{READY}DSK1.HELLO{ENTER}"` (needs HELLO as a TIFILES DIS/FIX 80 file or on a disk image), note `state`, >2022–>202B, >3F30–>3FFF, >A000–>A039 and VRAM >0800–>0BFF. Load `hello.obj` while paused: all the same, except R11.
14. Real programs, from a **fresh launch** (RAM still holds its power-up `FF 00`, which shows bytes a loader left out): insert `Cosmic-Cretins--XB-EA5.dsk`, Disk Explorer, CRETINS-F, **Load into Memory…**: the title screen. The same through the Editor/Assembler's option 5 (`DSK1.CRETINS-E`). >A000 up matches at a breakpoint at >AD54.

## Other hardware

15. Extended BASIC inserted, >2000 cleared: `hello.obj` is refused, naming VMBW; `plain.obj` fills a line with A; `ret.obj` restarts the console. No cartridge: `plain.obj` runs.
16. Settings > Memory None: refused. SuperAMS, Myarc and CorComp cards: `hello.obj` runs.
17. TI-99/4QI and TI-99/4: steps 3 and 6. Built-in TMS9918A and F18A: step 3.

## Without `-AutomationMenu`

18. `open -a` `hello.obj`: asks first. `noentry.obj`: asks which DEF, or **Load Without Running**. `caller.obj` and `sub.obj` in one `open`: one question, linked. `GAME` alone: asks for its folder; Cancel gives an error naming GAMF.

## Menu and Disk Explorer

19. EDITASMA.DSK, catalog: select DEBUG, **Load into Memory…** (at the Editor/Assembler's menu, with automation, so it isn't started). `type` `"4{READY}DEBUG{ENTER}{READY}"`: `*** 99/4 DEBUGGER ***`.
20. Emulator > Load E/A Program… with the State panel's File names `caller.obj,sub.obj`: linked. Emulator > Load Recent E/A Program > `hello.obj`: runs.
21. `.rpk`, `.bin`, `.dsk`, `.wav` and `.tistate` files still open with `open`.
