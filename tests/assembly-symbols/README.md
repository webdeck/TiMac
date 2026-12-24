# Assembly symbols

Labels from xas99 and xga99 listings, and xas99 symbol files, in the CPU Explorer, Memory Explorer, Breakpoints window and MCP server. See **Symbols** in `docs/object-files.md`. The parser and relocation run without the app: `tools/object-loader-check/run.sh`.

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

## Console GROM listing (needs TI's GPL source as one text file, not in the repo; copy it to `<folder>` as `congrom.txt`)

Console TI-99/4A. First run `tools/object-loader-check/run.sh -gpl <listing>`: 2,004 symbols, All passed.

25. `load_object` `congrom.txt`: 2004 console GROM symbols. `con4ar0.txt` loads beside it: `peek` cpu `TRYAGN` and grom `EXEC20` (>4DEB) both work; `EXEC20` in cpu is an error.
26. TI BASIC, `10 PRINT "HI"`, a GPL PC breakpoint (kind 13) at `"EXEC20"`, `RUN`: "GPL PC reached >4DEB (EXEC20)", and `state` shows `GPL PC >4DEB (EXEC20)`. `"NOPE"`: error, nothing changed.
27. GPL Explorer: `CASE @ERRCOD+1` with EXEC20 at the right, CONT with PARCON above it. Its rows stay in place when running.
28. GROM Explorer, Disassembly from >4DEB: `BR   EXEC7`, `BR   ERROR$`; EXEC5 `CLR  @VARW`; `ST   LESS+OFFSET,RAM(@VARW)`.
29. Breakpoints, the GPL PC row: type `exec20+4` in Label: 4DEF. `NOPE`: unchanged.
30. Settings > Emulator, TI-99/4: `peek` grom `EXEC20` is an error, and `congrom.txt` is refused. TI-99/4QI, TI-99/4A, and the Grommy2 on: `EXEC20` works.
31. `quit` and launch: `EXEC20` works. Remove Symbols: it's an error, the menu item is disabled, and still after another launch.

## Cartridge listings

Needs a cartridge's own listings, which aren't committed: here Parsec's (`Parsec ROM Source Code.txt` and `Parsec GROM Source Code.txt`), copied to `<folder>` with `parsec.rpk` and `munchman.rpk`.

32. With no cartridge, `load_object` of either: "no cartridge is inserted". With `munchman.rpk`: it doesn't match.
33. `open` `parsec.rpk`, `load_object` both, then `con4ar0.txt` and `congrom.txt`: 790 cartridge ROM and 282 cartridge GROM symbols, and the console's.
34. `peek` cpu `WRTBYT` is >7338, grom `BEGIN` >601D. `remove_cartridge`, or `munchman.rpk`: `WRTBYT` is an error, and `BEGIN` the console's (>1503). `parsec.rpk` again: as before.
35. Start the game with a PC breakpoint (kind 0) at `"WRTBYT"`: `state` shows `PC >7338 (WRTBYT)`.
36. Memory Explorer, Disassembly from >6B24: ENDCHK `CB   @KUNIT,@H02`, `JEQ  ENDCK1`. GROM Explorer from >63D7: GOSTR `XML  >70`, QUIT `CLR  @MOTION`. Module Explorer, Disassembly: the same in its ROM and GROM 3 banks, and its rows stay in place when running.
37. `save_state`, `remove_cartridge`, `load_state`: `WRTBYT` works. `quit` and launch: it still does.
38. FinalGROM 99 with a folder of Parsec (`PARSECC.BIN`, `PARSECG.BIN`) and another image: no `WRTBYT` in the browser, >7338 once Parsec runs, none after Cartridges > Reset FinalGROM99.
39. Remove Symbols, `quit`, launch: `WRTBYT` is an error.

## xga99 listing

`make-files.sh` makes `ticker.rpk`, `ticker.lst` and `ticker.sym` from `ticker.gpl`. Start with no cartridge and no symbols.

40. `load_object` `ticker.lst`: "no cartridge is inserted". `ticker.sym`: an error. `open` `ticker.rpk`, `ticker.lst` again: 9 cartridge GROM symbols.
41. `peek` grom `LOOP` is >603D (`03 90 10`), `TITLE` is `TICKER`; `COUNT` is an error, as it's an EQU.
42. `breakpoints` with a GPL PC breakpoint (kind 13) at `"WAIT"`, start TICKER from the menu: it stops at "GPL PC reached >6056 (WAIT)".
43. GROM Explorer, Disassembly from >6036: `MOVE TEXT_LEN FROM ROM(TITLE) TO RAM(CORNER)`, LOOP `SCAN`, `INC  @COUNT`, `BR   !`, `ST   @COUNT,RAM(CORNER+TEXT_LEN)`. The GPL Explorer shows WAIT and `CEQ  @COUNT+1,@COUNT`. Module Explorer, Disassembly: the same lines.
44. `remove_cartridge`: `LOOP` is an error. `quit`, launch, `open` `ticker.rpk`: >603D again. Remove Symbols afterwards.

## Source lines

45. Editor/Assembler inserted, paused: `load_object` `hello.obj`, `step`. `state` has `Source HELLO  LWPI WS`, and the CPU Explorer the same under the instruction. While running, the rows below it stay in place.
46. Memory Explorer, Disassembly, `A000`, check Listing: IDT, REF and DEF without addresses, then `HELLO  LWPI WS` marked ▶; `MSG    TEXT 'HELLO FROM TIMAC!'` is one row, and `WS     BSS  32` is followed by >A05A. The window is wider, and back to its width with Listing off.
47. `poke` >A014 `0000` while paused: that row is disassembly, the others stay. 
48. `ticker.rpk` and `ticker.lst`, GROM Explorer, Listing, `6030`: the comments and EQUs, then `all  32`. `Forward` starts after the last row, `Back` returns. Find `no label` selects >6040. Module Explorer: the same rows.
49. A GPL PC breakpoint at `"LOOP+3"`: the GPL Explorer shows `ceq  ';', @count        ; COUNT is no label here`.

50. Put a 100-character comment on an instruction in a copy of `ticker.gpl` and `hello.a99`, assemble and load them: every explorer that shows it keeps its width, and scrolls sideways to the comment's end.

51. `con4ar0.txt` and `congrom.txt`, Listing: from >0060, `MOVB @R6LB,@GRMWA(R13) ) Load GROM address`, and the comment block above ABOPS; GROM >4DEB `EXEC20 CASE @ERRCOD+1         WHAT TYPE OF RETURN`. While running with the CPU, GPL, Memory and GROM Explorers open, >8379 still counts 60 a second. Parsec's listings: >6B24 `ENDCHK CB   KEYBRD,H02           KEY BOARD# A TWO ALREADY?`.

## ROM banks

52. `banks.rpk`, `load_object` `banks.lst`: 10 cartridge ROM symbols. `breakpoints` with `"address": "work1"`: bank 1. Start BANKS: it stops at >6038 (work1), `Source work1  li   r2,only1          ; in the other bank`. With `"work0"` it stops at the same address in bank 0, `inc  @count            ; one more`.
53. Stopped in bank 1: `peek` `work0` says bank 1 is selected. Memory Explorer, Listing, `6026`: the shared code, then `bank 1` and its lines; in bank 0, bank 0's.
54. Breakpoints window: typing `work1+4` as the label of a PC breakpoint sets >603C and bank 1. >6038 without a bank has no label; `main` needs none.
55. Module Explorer: `ROM bank 1` shows `work1`, `ROM bank 0` `work0`, whichever is selected.
56. While BANKS runs with the CPU and Memory Explorers open, nothing in them moves.
57. `banksi.rpk` (inverted): `work0` is in bank 1, `work1` in bank 0. `banks.sym` alone with `banks.rpk`: `WORK1` at >6038 in bank 1.
58. `one.rpk` and `one-bank.lst`: `second` at >6100 in bank 1 only. With `banks.rpk` it doesn't match.
59. FinalGROM 99 with `banksc.bin` (from `banks.rpk`) in its folder: `main` and `work1` as in 52 while BANKS runs, none in the browser.

## Without `-AutomationMenu`

16. `open -a <app>` `old/sub.obj old/sub.lst`: asks which DEF, loads, then an alert says `sub.lst` doesn't match.
17. `open -a <app>` `caller.obj sub.obj sub.lst caller.lst`: one question, no alert; `peek` `SUB` shows `05 85`.

## Other assemblers and GCC

The formats are checked by `tools/object-loader-check/run.sh`; `-real <listing or .elf> <image> <address>` compares a real file with its program. In the app, with files that aren't in the repository:

1. Load Symbols… with an Asm994a listing of the 4A's console ROM (`ROM-4A.lst`). Expected: 888 console ROM symbols, and the CPU Explorer shows its labels.
2. Insert a cartridge built with GCC, then load its `.elf`. Expected: its symbols, with functions' names in the CPU Explorer; another cartridge's is refused.
3. Build the cartridge in `gcc/` with tms9900-gcc (github.com/mburkley/tms9900-gcc): `make -C tests/assembly-symbols/gcc TOOLS=<its bin folder> OUT=<a folder outside the repository>`. Insert `gcctest.bin` and choose GCC TEST. Expected: `GCC SUM 5050`.
   - Load Symbols… with `gcctest.map`. Expected: 13 symbols. A PC breakpoint on `add_up`, then a reset and GCC TEST again, stops at it, and the CPU Explorer shows `BL   @add_up` and the label `add_up`.
   - `tools/object-loader-check/run.sh -map <gcctest.map> <gcctest.elf>`. Expected: `All passed`; only static functions and `start.asm`'s local labels are "only in the ELF". Repeat with `FLAGS="-Os -ffunction-sections"` in another folder, which adds libgcc's symbols.
4. Load an object file beside its Asm994a listing of the same name. Expected: the symbols load with it.

## GenASM and GenLINK (Geneve)

With MDOS in DSK1 and, in DSK2, a copy of the GenASM disk with a small DIS/VAR 80 source and this control file (`CTL`): `ADD DSK2.TESTO`, `DEBUG DSK2.TESTS`, `SYMTAB`, `SAVEALL DSK2.TESTP,0`, `EXIT`, with `LIST DSK2.LINKLST` first.

1. `ASM TEST,TESTO,TESTL,RSG`, then `LINK CTL`. Export `TESTS`, `LINKLST` and `TESTL`.
2. Load Symbols… with `TESTS`, plain and as TIFILES, then `LINKLST`. Expected: every label, then the DEFs only.
3. Load `TESTL`. Expected: refused, because its labels are relocatable; the message names GenLINK's file.
4. With `TESTS` loaded, set a PC breakpoint on a label's address and run `TESTP`. Expected: it stops there, and `state` and the CPU Explorer name the label.

Last run: 2026-12-24, passed on the 4A and the Geneve.
