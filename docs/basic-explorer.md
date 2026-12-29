# BASIC Explorer (TI BASIC and Extended BASIC)

The TI BASIC Explorer (`⌥⇧⌘B`, `BasicView`, `BasicViewModel`) shows a running TI BASIC program: its listing beside its variables, value stack, scratchpad pointers and open files. TI BASIC's memory layout is described in `manuals/tiintern.pdf` p.132–135; the facts below were also checked on the running machine.

## The reader

`BasicReader` (`Emulator/BasicInterpreter.swift`) is pure: it reads through a `BasicMemory` (scratchpad bytes, program bytes), so `tools/basic-reader-check/run.sh` checks it against a memory image dumped from TiMac (listing, GOSUB lines, variables, stack, breakpoint targets, every condition). `BasicDialect` holds the pointer addresses and the console ROM's line-start PC; only `tiBasic` exists. Extended BASIC is meant to add its own dialect (CPU RAM with 32K, its own line-start hook).

`BasicMemory.live` reads the scratchpad live and takes a 16K VRAM copy from `VideoDisplayProcessor.liveVRAM()`. pico9918-core's `vram` pool is a copy refreshed once a frame, so a read at a line start saw the values from before the line's writes; `liveVRAM()` reads the core itself.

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

- **Line table:** 4-byte entries (line number, pointer to the line's first token, after its length byte), the highest number at the lowest address. `BREAK` sets the top bit of its lines' numbers, which the reader drops (before, those lines vanished from the listing). Lines are detokenized by `TIFileDecoder.detokenize`; the 99/4's keyword tokens are the same as the 4A's (checked in both GROM 1 images).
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

XB 1.1 (`extended_basic.rpk`) only; other XB versions have their line loop elsewhere. `BasicDialect.extendedBasic` uses the same scratchpad pointers.

- **Which BASIC:** `BasicDialect.active(pc:)` (live). XB needs its ROM in the cartridge port (`isExtendedBasicMapped` checks the bytes at the hooks), then the PC in >6000->7FFF or the GROM address at >6000 or up (XB's GPL). The console ROM and GROMs keep the last answer, since XB calls console routines too. TI BASIC chosen from XB's menu reads as TI BASIC.
- **Hooks** (cartridge ROM, the same in both banks): line start >6516 (`MOV @>832E,@>832C`), line done >65AE (`MOVB @>8344,R0`). The loop pushes >65A6 on the GPL substack while a statement runs (`returnMarker`); it returns to >65A8, which runs the next statement after `::` or falls into the line done. `BasicDialect.atHook` answers for either BASIC.
- **32K:** with the 32K, XB puts the line table in high memory (`programInCPU`: >8330 at >A000 or up; >8389, XB's own flag, is non-zero only while a program runs). It puts the line table, program text, numbers and array elements in the 32K's high memory; the symbol table, strings, value stack and PABs stay in VRAM. Then a number's symbol slot (entry + 6) points at its 8 bytes, and an array's limits are followed by a pointer to its elements. `BasicMemory.byte(_:cpu:)` reads either.
- **Without 32K:** the TI BASIC layout.
- **SUB parameters by reference** (symbol flag >20): the slot holds the caller's value (or string slot) address; with 32K it points at a word in CPU memory holding that address.
- **Subprogram table** (>833A): flags (>40 a built-in CALL), name length, next, name pointer; a SUB then lists its parameters' symbol entries up to a zero word, then its text pointer, its line table entry + 2 and its own symbol table. The Variables tab shows the main program, then each SUB in listing order (`BasicReader.scopes`).
- **SUB calls on the value stack:** two entries; the upper one is (subprogram entry, >6A00, caller's symbol table, 0), the lower one starts with the caller's text pointer and line pointer. Inside a SUB, >833E is the SUB's table, so the main program's is the lowest frame's.
- **FOR, GOSUB and DEF on the value stack** aren't TI BASIC's, since they return into a line. A FOR is four entries: the limit, the step, (line pointer, text pointer), then (symbol entry, >6700, value pointer). A GOSUB is (0, >6600, text pointer, line pointer), a DEF (text pointer, >6800). The same with and without 32K, where the lines are in CPU memory. Before, they were read as TI BASIC's ("return to line ?").
- **SUB tokens:** SUB >A1, SUBEND >A8, CALL >9D; `!` (>83) ends the statements like REM. No line may follow the SUBs.
- **Step Over** also takes a CALL of one of the program's SUBs (the same value stack test).
- **Variable breakpoints:** values in the 32K are watched through `Breakpoints.memoryWrite` (`BasicRange.inCPU`). Inside a SUB the caller's variables don't resolve, so XB keeps the last watch and holds a pending write until the variable resolves again (back in the caller).
- **Sprites:** the attribute table at >0300 and motion table at >0780 (XB's), up to the >D0; a deleted sprite (row >C0) is left out. Shown and edited in CALL SPRITE's terms (character − >60, color + 1, row and column + 1).
- **Links:** after CALL INIT (>AA55 at >2006), the DEF table from the word at >2004 up to >4000: 6-character name, address.
- Tested in the app (4A): line breakpoints in a SUB, Step Over a CALL, variables per SUB, by-reference parameters, a CPU-memory variable breakpoint across a CALL, Break on Write… on a SUB's variable, number and sprite edits, Links, row frames paused and running, TI BASIC with and without the XB cartridge, and XB without 32K. On the 4QI and 99/4: line breakpoints, Step Over a CALL and a variable breakpoint. The window's minimum width (940) fits the Sprites tab's seven columns (the tabs pane needs 520); extra width goes to the listing. A program typed at the XB prompt shows, with and without 32K.

## Elsewhere

- **MCP:** `state` has a `BASIC line … running … at line start …` line and, after a hit, `Breakpoint hit: …`; `open_window` takes `basicExplorer`; `breakpoints` takes kinds 16 and 17.
- **Refresh:** like every explorer, the window refreshes only while visible (`AppModel` occlusion tracking).
- **Test:** `tests/basic-explorer/`.
