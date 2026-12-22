# Assembly symbols

Labels from xas99 listings and symbol files in the CPU Explorer, Memory Explorer, Breakpoints window and MCP server. See **Symbols** in `docs/object-files.md`. The parser and relocation run without the app: `tools/object-loader-check/run.sh`.

Last run: 2026-12-22, passed on the 4A.

## Setup

1. `tests/assembly-symbols/make-files.sh <xdt99>/xas99.py <folder>` (outside the repo). It makes the `object-files/` programs too.
2. Launch the test app with `-MCPServer YES -AutomationMenu YES`; grant `carts`, then `<folder>`. `breakpoints` with `set` `{}`, `open` `editor_assembler.rpk`, `pause`.

## Two linked modules

3. `load_object` `caller.obj`, `sub.obj` (full paths): 2 symbols from `caller.lst` at >A000, 1 from `sub.lst` at >A00C.
4. `step` three times. `state`: PC >A00C (SUB), Instruction >A006 (M1) `BL   @SUB`.
5. `peek` `SUB` and `>A00C`: the same bytes, `05 85`. `peek` `M1+4`: >A00A. `peek` `NOPE`: error.
6. `breakpoints` with `set` a PC breakpoint (kind 0) at `"SUB+2"`; `resume`: "PC reached >A00E (SUB+2)". With kind 11 at `">A900"`: "Wrote >… to >A900 by >A00E (SUB+2) MOV  R5,@>A900". `"NOPE"`: error, nothing changed.
7. `load_object` `old/sub.obj`, `caller.obj`: loaded, but no symbols from `old/sub.lst` (it doesn't match); `caller.lst` at >A008.

## Windows (paused, after step 3)

8. CPU Explorer, stepped to `BL`: `BL   @SUB`, with `M1` at the right. Running and paused, its rows stay in place.
9. Memory Explorer, Disassembly from >A000: a label column with MAIN, M1 and SUB; `BL   @SUB`, `JMP  M1`. With TiMac in front, Edit > Find > Find… `M1` selects >A006. The hex view has no labels.
10. Breakpoints, a PC row: type `m1+4` in Label: Address A00A. `NOPE`: unchanged. The Hits column shows without scrolling.
11. Emulator > Remove Symbols: `BL   @>A00C` at once, the label column goes, and the menu item is disabled.

## Other files

12. `hello.obj` (its listing has no `-S`): `LWPI WS`, `LI   R1,MSG`, `BLWP @VMBW`, `INC  @COUNT`, `LI   R0,>0044`. `equ/hello.obj` (`-E`): the same, and `peek` `VDPWA` shows >8C02.
13. `GAMF` (option 5): 2 symbols from `GAME.lst`; `peek` `FV1`: >A016.
14. `open -a <app>` `caller.obj sub.obj sub.lst` together: linked, with both listings.
15. `noentry.obj` (no listing): only HELLO. With the State panel's File names `hello.lst`, Emulator > Load Symbols…: 5 symbols at >A000. `caller.lst`: refused.

## Console ROM listing (needs TI's `con4ar0.txt`, not in the repo; copy it to `<folder>`)

Console TI-99/4A.

18. `load_object` `con4ar0.txt`: 866 console ROM symbols. A PC breakpoint at `"TRYAGN"` stops at >0078; clear it and `step` twice: `JLT  ABOPS` at PROCSS.
19. Memory Explorer, Disassembly from >0060: LDKADD, RESET, NEXT, TRYAGN, PROCSS, ABOPS; `SZCB @BIT2,@STATUS`; `LIMI >0002`.
20. `load_object` `hello.obj`: `peek` `XML` (>0608) and `LOOP` (>A018) both work, and its code still shows `CLR  @>8374` and `LI   R0,>0044`.
21. Settings > Emulator, TI-99/4: `peek` `XML` is an error, and `con4ar0.txt` is refused. TI-99/4QI, then TI-99/4A: `peek` `XML` works again.
22. Emulator > Remove Symbols: `peek` `XML` is an error. Load Symbols… with File names `con4ar0.txt`: it works again.
23. `quit` and launch again, without opening `<folder>`: `peek` `XML` works. Remove Symbols, `quit`, launch: it's an error.
24. Load it, choose the TI-99/4, `quit` and launch: `peek` `XML` is an error; back on the TI-99/4A it works.

## Without `-AutomationMenu`

16. `open -a <app>` `old/sub.obj old/sub.lst`: asks which DEF, loads, then an alert says `sub.lst` doesn't match.
17. `open -a <app>` `caller.obj sub.obj sub.lst caller.lst`: one question, no alert; `peek` `SUB` shows `05 85`.
