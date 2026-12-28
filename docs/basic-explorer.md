# BASIC Explorer (TI BASIC, Extended BASIC, Extended BASIC II and the Geneve's ABASIC)

The TI BASIC Explorer (`⌥⇧⌘B`, `BasicView`, `BasicViewModel`) shows a running TI BASIC program: its listing beside its variables, value stack, scratchpad pointers and open files. TI BASIC's memory layout is described in `library/manuals/LANGUAGE/GPL/TI Intern - Heiner Martin.pdf` p.132–135; the facts below were also checked on the running machine.

## The reader

`BasicReader` (`Emulator/BasicInterpreter.swift`) is pure: it reads through a `BasicMemory` (scratchpad bytes, program bytes), so `tools/basic-reader-check/run.sh` checks it against a memory image dumped from TiMac (listing, GOSUB lines, variables, stack, breakpoint targets, every condition). `BasicDialect` holds the pointer addresses and the line loop's PCs: `tiBasic`, the Extended BASIC in the cartridge port, or `basicII`.

`BasicMemory.live(_:)` reads the scratchpad live and takes a 16K VRAM copy from `VideoDisplayProcessor.liveVRAM()`. pico9918-core's `vram` pool is a copy refreshed once a frame, so a read at a line start saw the values from before the line's writes; `liveVRAM()` reads the core itself.

| Pointer | Holds |
|---|---|
| >8318/>831A | String space start/end |
| >8324 | Value stack base (also the top of the character definitions: >06F8 on the 4A, >05F8 on the 99/4) |
| >836E | Value stack top: the latest entry's address |
| >832C | Text pointer: the token being run |
| >832E | The current line's line table entry + 2 (its token pointer) |
| >8330/>8332 | Line table: first byte (the highest line number) and last byte |
| >833C | PAB list |
| >833E | Symbol table |
| >8343 | OPTION BASE |
| >8344 | Run flag: non-zero while a program runs, but also the line number being entered or listed at the prompt (see **Running**) |
| >8370 | Top of VRAM in use |

- **Line table:** 4-byte entries (line number, pointer to the line's first token, after its length byte), the highest number at the lowest address. `BREAK` sets the top bit of its lines' numbers, which the reader drops (until 2026-12-26 those lines vanished from the listing). Lines are detokenized by `TIFileDecoder.detokenize`; the 99/4's keyword tokens are the same as the 4A's (checked in both GROM 1 images).
- **Symbol table:** flags (>80 string, >40 DEF function, low 3 bits the dimension count), name length, next entry, name pointer, value. A number is 8 radix-100 bytes, a string a pointer to its characters (0 when empty). An array has a limit word per dimension, then limit + 1 elements per dimension, row-major, whatever OPTION BASE says (with OPTION BASE 1, index 0 is allocated and not shown).
- **String space:** each string is a pointer back to its slot, a length byte, the characters, and the length again.
- **Value stack:** 8-byte entries from base + 8 up to the top. A FOR is three: the limit, the step, then (symbol entry, >6700, value pointer, line pointer). A GOSUB is (line pointer, >6600). Strings have >65 in the second word, DEF >68; a variable reference is (symbol entry, >0000, value pointer). Line pointers point at entry + 2. Shown top first.
- **PABs** (the Files tab): next entry, file number, internal offset, then the DSR's PAB (opcode, flags, buffer, record length, character count, record number, screen offset, name length, name).
- **Running:** >8344 alone can't tell: RUN sets it to >0001 and CON to >FFxx, but at the prompt the ROM keeps the line number it is entering, listing or numbering there (after typing `20 GOTO 10` it holds >0014). `BasicReader.isProgramRunning` also requires the line loop: the PC between lines (from the LIMI 3 before the key scan to the jump back after the line done return), the ISR's return PC (>83DC, R14 of its workspace >83C0) there, or the loop's return (line done - 2: >19CA on the 4A) on the GPL subroutine stack (>8380 up to >83xx, xx the byte at >8373) while a statement runs. Checked on the 4A and 99/4: false at the prompt and after BREAK, true in 50 pauses of a running program; false during RUN's set-up (about 0.25 s, before the first line). The explorer's Pause/Play and Step Line need it, `state`'s `running` and the current line follow it.
- **Not active:** the window shows no program when the pointers aren't sane. That includes a pause inside a disk DSR, which uses >8360–>837F (the value stack top and the top of memory) as scratch.

## The line-start hook

The console ROM's line loop runs `MOV @>832E,@>832C` (`BasicDialect.lineStartInstruction`) once before every program line, and only while one runs (in immediate mode it jumps past it). It is at >1990 in the 99/4A and 4QI ROM (the QI only replaces GROM 0) and at >19BA in the 99/4's, so `MainMemoryPool.loadConsoleROM` searches the ROM for it and sets `BasicDialect.lineStartPC`. Without it, the explorer disables stepping and says so.

The line done return (`BasicDialect.lineDonePC`, >19CC in the 99/4A and 4QI ROM, >19F6 in the 99/4's) is where every line that ends normally comes back, the last one included: it moves >832E to the next entry (4 lower), and jumps to the end of the program at >1A34 when that is below >8330, or back to the key scan (BREAK) and the line start. At the line start the loop pushes its return with `MOV @>18C6,*9`; the word there is the return - 2, since the GPL return branches to it + 2. `findLineDone` follows that and checks for `MOV @>8344,R0` there. When stopped at it, >832E still holds the line just run (or a NEXT's or GOTO's target), so the explorer shows `BasicReader.nextLineNumber`, the entry below, as "(runs next)", or that the program ends.

## Stepping

`TMS9900CPU.stepBasicLine(over:)` sets a `BasicStep` and resumes; the run loop checks it next to the GPL step, before the PC breakpoints, and stops *before* the line-start instruction runs. The exit block re-decodes and clears it on any stop.

- **Step Line:** stops the next time the CPU reaches the line start after leaving it.
- **Step Over:** enabled only when paused at the start of a line with a GOSUB token (`BasicLine.hasGosub`, which skips strings, line numbers and REM text; `ON … GOSUB` counts). It also waits for the value stack top (>836E) to be back at or below its value now, so the subroutine's lines run.

## Breakpoints

Two kinds (`docs/breakpoints.md`), both tested at the line start in `Breakpoints.checkPC`:

- **BASIC line (16):** the line number (decimal) of the line about to run, from >832E.
- **BASIC variable write (17):** at each line start the variable is resolved through the symbol table (`BasicReader.resolve`) to the VRAM bytes a write changes: a number's 8 bytes, a string's pointer slot, or every element of a whole array. A string assignment, even of the same text, writes a new string and then the slot; the characters aren't watched, since garbage collection moves them. `Breakpoints.vramWrite` marks a write to those bytes pending, with the line running; the line done return evaluates the condition on the new value and stops there, right after the line that wrote, so a write in the last line run and one just before a BREAK are caught. The next line start evaluates anything left pending (a line that didn't end normally). Not caught: a write in a line that then fails with an error, such as `INPUT A,B` after A is written.

## Editing (paused)

A number's value field takes a decimal number (`radix100Bytes`). A string's takes text of the same length only (quotes optional), since its length is stored on both sides. Both write through `pokeVRAM` and `Breakpoints.markVRAMEdited`.

## Extended BASIC

XB 1.1 (`extended_basic.rpk`), the versions made from it, which keep its line loop where it was, and XB 1.00 (`extended_basic_100.rpk`), whose loop is the same but >28 lower. `BasicDialect.mappedExtendedBasic` tells them apart by the bytes at the hooks; the scratchpad pointers are the same. Run in the app 2026-12-26: 1.00, 1.1, 2.5, 2.8 GEM (menu entry 2), Extended BASIC Plus, Mechatronic, Triton Super Extended BASIC, RXB 2.4, 2000, 2012, 2020 and 2026. By their ROM bytes only: 2.7, 2.9 GEM, the MAXIMEM's and the other RXBs. Not supported: Expanded BASIC #3.1 (`xb3.rpk`; its ROM is rearranged), GW-BASIC and Cortex BASIC; the window says there's no BASIC program for `xb3`.

- **Which BASIC:** `BasicDialect.active(pc:)` (live). XB needs its ROM in the cartridge port (`mappedExtendedBasic`), then the PC in >6000->7FFF or the GROM address at >6000 or up (XB's GPL). The console ROM and GROMs keep the last answer, since XB calls console routines too. TI BASIC chosen from XB's menu reads as TI BASIC.
- **Hooks** (cartridge ROM, the same in both banks): line start >6516 (`MOV @>832E,@>832C`), line done >65AE (`MOVB @>8344,R0`); in 1.00 >64EE and >6586, and the addresses below are >28 lower too. The loop pushes >65A6 on the GPL substack while a statement runs (`returnMarker`); it returns to >65A8, which runs the next statement after `::` or falls into the line done. `BasicDialect.atHook` answers for either BASIC.
- **32K:** with the 32K, XB puts the line table in high memory (`programInCPU`: >8330 at >A000 or up; >8389, XB's own flag, is non-zero only while a program runs). It puts the line table, program text, numbers and array elements in the 32K's high memory; the symbol table, strings, value stack and PABs stay in VRAM. Then a number's symbol slot (entry + 6) points at its 8 bytes, and an array's limits are followed by a pointer to its elements. `BasicMemory.byte(_:cpu:)` reads either.
- **Without 32K:** the TI BASIC layout.
- **SUB parameters by reference** (symbol flag >20): the slot holds the caller's value (or string slot) address; with 32K it points at a word in CPU memory holding that address.
- **Subprogram table** (>833A): flags (>40 a built-in CALL), name length, next, name pointer; a SUB then lists its parameters' symbol entries up to a zero word, then its text pointer, its line table entry + 2 and its own symbol table. The Variables tab shows the main program, then each SUB in listing order (`BasicReader.scopes`).
- **SUB calls on the value stack:** two entries; the upper one is (subprogram entry, >6A00, caller's symbol table, 0), the lower one starts with the caller's text pointer and line pointer. Inside a SUB, >833E is the SUB's table, so the main program's is the lowest frame's.
- **FOR, GOSUB and DEF on the value stack** aren't TI BASIC's, since they return into a line. A FOR is four entries: the limit, the step, (line pointer, text pointer), then (symbol entry, >6700, value pointer). A GOSUB is (0, >6600, text pointer, line pointer), a DEF (text pointer, >6800). The same with and without 32K, where the lines are in CPU memory. Until 2026-12-26 they were read as TI BASIC's ("return to line ?").
- **SUB tokens:** SUB >A1, SUBEND >A8, CALL >9D; `!` (>83) ends the statements like REM. No line may follow the SUBs.
- **Step Over** also takes a CALL of one of the program's SUBs (the same value stack test).
- **Variable breakpoints:** values in the 32K are watched through `Breakpoints.memoryWrite` (`BasicRange.inCPU`). Inside a SUB the caller's variables don't resolve, so XB keeps the last watch and holds a pending write until the variable resolves again (back in the caller).
- **Sprites:** the attribute table at >0300 and motion table at >0780 (XB's), up to the >D0; a deleted sprite (row >C0) is left out. Shown and edited in CALL SPRITE's terms (character − >60, color + 1, row and column + 1).
- **Links:** after CALL INIT (>AA55 at >2006), the DEF table from the word at >2004 up to >4000: 6-character name, address.
- Tested in the app (4A): line breakpoints in a SUB, Step Over a CALL, variables per SUB, by-reference parameters, a CPU-memory variable breakpoint across a CALL, Break on Write… on a SUB's variable, number and sprite edits, Links, row frames paused and running, TI BASIC with and without the XB cartridge, and XB without 32K. On the 4QI and 99/4: line breakpoints, Step Over a CALL and a variable breakpoint. The window's minimum width (940) fits the Sprites tab's seven columns (the tabs pane needs 520); extra width goes to the listing. A program typed at the XB prompt shows, with and without 32K.

## Extended BASIC II (TI-99/8)

The TI-99/8's own BASIC, in its ROM 1 and GROMs. It keeps Extended BASIC's tokens and line table, but the program, symbols and strings are in the console's 64K DRAM, reached through 32-bit pointers and the mapper. `BasicMemory.byte` reads the DRAM for it (`TI998Board.physicalByte`) and `vram` the VDP's memory; the low words of the pointers are enough. Worked out from the ROM and the running machine, as there is no source for it. The code is the `BasicReader` extension at the end of `BasicInterpreter.swift`.

| Pointer (low word) | Holds |
|---|---|
| >8300/>8302 | Line table: first byte and last byte (equal with no program) |
| >8304 | End of the program text, where the symbols start |
| >830E | Subprogram table |
| >8312 | The current line's line table entry (not + 2) |
| >8316/>8326 | Start and end of the strings |
| >832E | Symbol table |
| >833C | Text pointer, a CPU address in the window at >B000 |
| >8346 | Run flag; it stays set after an error, so `isProgramRunning`'s other tests are needed here too |
| >836E | Value stack top, a CPU address |
| >8502 | Next DATA |

- **Which BASIC:** on the TI-99/8 always this one; `isBasicIIActive` checks the pointers, so the title screen and cartridges show no program.
- **Hooks** (ROM 1, at >6000 while it runs): line start >60E8 (`CLR @>8310`), line done >616E (`MOV @>8346,R0`), marker >6166. A GOTO goes to the next line start without the line done, so a variable breakpoint stops there instead.
- **Symbols:** flags (>80 INTEGER, >40 string, >20 by reference, >10 DEF, low 3 bits the dimension count), name length, next (4 bytes), the name itself, padded to an even length, then the value: 8 radix-100 bytes, an INTEGER's 2, or a string's 4-byte slot. An array has a pointer to its elements, their count and a limit per dimension. With OPTION BASE 1 index 0 isn't allocated, which is how the reader tells: no pointer to the OPTION BASE was found. By reference, the value is a pointer to the caller's value.
- **Strings:** their slot's address (4 bytes) and length (2) come before the characters.
- **Subprogram table:** the same header (>02 a built-in CALL, >04 a SUB, >01 while it runs), then for a SUB its line table entry, text pointer, symbol table (0 without variables of its own) and parameters.
- **Value stack:** 8-byte entries from >AF00 down, so Step Over's test is the other way round. The word at >853A is what the mapper adds for >A000. The third byte is the kind: >67 GOSUB, >68 FOR (four entries: symbol, value, step, limit), >6B an integer, >6D a SUB's CALL (two entries: subprogram; line and the caller's symbol table), >80 and up a string.
- **Files:** pairs of string entries from >AF00 up: the PAB, with the file number in the fourth byte, and the record buffer. Only the Hexbus drive's work (`docs/ti99_8.md`).
- **Sprites:** the tables are where Extended BASIC has them, but all 32 count and the character has no >60 added.
- **Variable breakpoints:** `Breakpoints.noteBasicWrite` turns the CPU address written into a DRAM one.
- **No Links tab:** its assembly support wasn't looked into.
- Tested in the app 2026-12-26 (`tests/ti99-8/`).

## ABASIC (Geneve)

ABASIC is an MDOS program. `ABasicReader` (`Emulator/ABasic.swift`) reads it from physical memory, through a byte closure like `MDOSReader`'s. Names below are the labels of its source (github.com/BeeryMiller/ABasic, a copy of 4.09 in `library/manuals/HARDWARE/GENEVE/Geneve/Source`). Everything in this section works by physical address, apart from the TI's BASICs, and only while the Geneve is in native mode; in TI mode the rest of this file applies.

- **Finding it:** no version numbers. `ABasicLoop` looks for the line loop's code in a task's header page, and takes `MEMTBL` from `GETPGM`'s operand (>FB00 in 4.09). It's ABASIC only if `MEMTBL` starts with the task's own pages, so a fork that holds a copy of the code isn't. 4.06, 4.08 and 4.09 have been run; some older copies (those with 3316PLUS and 3350PLUS) end the loop with other jumps and aren't recognized, and the window says there's no ABASIC.
- **Hooks,** by the bytes at the PC with WP >F000: line start (`EXEC10`), statement (`EXEC16`, `MOV R12,@SMTSRT`), line done (`EXRTN4`). `GOTO` goes to line start; `RETURN` and a `CALL` of a SUB enter in the middle of a line. Every hook also needs `PFLAG` >C000, a running program.
- **Task shown** (`currentABasicReader`): the running task if it's ABASIC, else the last one shown, else any. While the CPU runs, one that is running a program stays, so two don't take turns. Another task's R9 and R12 are at >0180 in its header page.
- **Program space** is 64K through `MEMTBL`+8, **data space** more than that through `MEMTBL`+16, by (page, offset). A value can go over a page's end, so `BasicVariable.cells` has the physical address of each byte.
- **Variables:** a header word (type >0700: 1 integer, 4 real, 5 string; >8000 DEF; >0080 array; >1000 a caller's array; >0070 dimensions; low 4 bits the value's word offset), the next entry, the name. With OPTION BASE 1, index 0 isn't allocated. In a SUB, `SYMTAB` is the SUB's; the main program's is in the outermost >1C stack mark.
- **Stack:** 16-byte entries from >E000 up to R9: >17 GOSUB, >18 FOR (four entries), >19 WHILE, >1B/>1C CALL, >1D/>1E DEF, >1F error.
- **Stepping** (`stepABasic`): Step Statement stops at the statement hook, except the first after a line start it began at, which is the one already shown. Step Over counts the GOSUB and CALL marks on the stack, so a FOR on the line doesn't matter.
- **Variable breakpoints** (`checkABasic`): watches by task and physical address, resolved again when `symbolStamp` changes. Writes count from any workspace, since `NEXT` adds with MDOS's math library, but not from >F020, garbage collection's. They are tested at all three hooks. In a SUB a pending write waits until the name is that variable again. `RUN` clears the variables before the first line, so what's pending at the line in `BLINE` is dropped.
- **Sprites:** ABASIC's number is the V9938's sprite. Rows, columns, characters and colors come from the VDP's tables; MDOS writes >D4 as the row of a deleted one and halves columns in the 512 pixel modes. Velocities are in MDOS's `SPRMTB`, found by its code (`MDOSReader.spriteMotion`); without it, the two columns aren't there. The word before it is how many sprites MDOS moves, which an edited velocity raises.
- **Status:** the last error is the BASIC number at `EENTRY`+8, its text from ABASIC's own table. `INPUT` clears key 1's `ON KEY` flag (`CLR @FKKEY` in `READLN`): ABASIC's doing.
- **Checks:** `tools/abasic-check/run.sh` tests the reader and the keywords on a made-up machine. Give it a dump of the 2 MB of physical memory (and R9 and R12 in hex) and it prints what it finds. The listings of BARRICADE and of a program with every ABASIC keyword were the same as ABASIC's own `LIST` to disk, apart from spaces.

## Elsewhere

- **MCP:** `state` has a `BASIC line … running … at line start …` line and, after a hit, `Breakpoint hit: …`; `open_window` takes `basicExplorer`; `breakpoints` takes kinds 16 and 17.
- **Refresh:** like every explorer, the window refreshes only while visible (`AppModel` occlusion tracking).
- **Test:** `tests/basic-explorer/`, `tests/xb-explorer/`, `tests/abasic-explorer/`.
