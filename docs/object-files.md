# Loading E/A programs straight into memory

Emulator > Load E/A Program…, Finder and `open -a`, the Disk Explorer's **Load into Memory…**, and the MCP server's `load_object`. Editor/Assembler option 3 object files (DIS/FIX 80) and option 5 programs (memory images). Test: `tests/object-files/`; the linker alone: `tools/object-loader-check/run.sh`.

## Files

- `Emulator/ObjectLoader.swift`: reads files, links them, follows option 5 chains. No emulator state, so the check compiles it alone. The tags are parsed once, by `TIObjectDecoder` (`HFDC/TIFileDecoder.swift`), which returns a `TIObjectFile` beside the text View Contents shows; `TIFileDecoder.memoryImages` walks option 5 chains for both.
- `Models/ObjectFileModel.swift`: the panel, questions and errors, and `install`, which writes the program and sets up the machine inside `performAtInstructionBoundary`. `TMS9900CPU.startProgram` sets WP, PC and ST.

## Which files

A TIFILES file, or the bytes alone: 80-byte records, lines of text, or a memory image. `.obj` and `.o` are registered (rank Alternate); any other name is recognized by its contents, after the known extensions (`AppDelegate.isKnownType`). A plain file starting with >01 counts as compressed object code only if all of it parses.

## Option 3

As the manual's chapter 19: modules from >A000 to >FFD7, then >2676 up to the REF/DEF table; absolute code where it says. Files opened together are linked; each load starts afresh. It refuses, writing nothing, what TI's loader stops at: a bad checksum, an illegal tag (D among them), a duplicate DEF (the utilities' names count when they're loaded), an unresolved REF, no room. G and H (symbol tables) are skipped. It also refuses code outside the memory expansion and scratchpad.

**Utilities.** VMBW, KSCAN, GPLLNK… are copied from the inserted Editor/Assembler's GROM: from >7000, three blocks of length, destination, bytes (>2000, >2022, and the REF/DEF table at >3F38). Without the cartridge, the copy it left in low memory is used, if >2000 holds >A55A and the table is intact. Without either, a file that REFs a utility is refused; VDPWA, PAD and the other plain addresses still resolve (`ObjectLoader.equates`). With the utilities, the DEFs and free-memory pointers are written too, so the Editor/Assembler's RUN and `CALL LINK` find the program.

**Start.** The END entry; else TiMac asks which DEF (under automation it doesn't start). While paused it stops at the entry. Loading without starting doesn't touch the CPU, so a program running in the same memory is overwritten under itself.

## Option 5

Each file's 6-byte header has its more-files flag, length and address. TI's loader copies `length` bytes from after the header. Many files count the header in the length, but about 40% of those on the sample disks don't, so `MemoryImage.bytes` takes up to `length` bytes past the header, as far as the file has them. Taking 6 fewer crashed Cosmic Cretins, and only after a fresh launch: later, RAM still held the missing bytes. The next file's name ends one character higher (`GAME`, `GAMF`; `GAME1.tfi`, `GAME2.tfi`). Any file of the chain finds the first, when its neighbors can be read; opened from Finder, the first asks for the folder (`DiskPreviewFolders`). Starts at the first file's address. Images for cartridge RAM at >6000 are refused.

## The machine at the start

Captured at the first instruction of programs the Editor/Assembler started:

| | Option 3 | Option 5 |
|---|---|---|
| WP | >20BA (USRWS) | >83E0 (GPLWS) |
| VDP R0–R7 | 00 E0 00 0E 01 06 00 F5 | the same, R7 F3 |
| Color table | F5 | 13 |

- The screen is blank (TI's leaves its own text up), with no sprites. The characters come from the console's GROM, whose routine at the address in >0018 names their table, so each console model has its own; ©, the cursor (>1E) and the edge character (>1F) are the Editor/Assembler's.
- The scratchpad is cleared but for what the interrupt routine, KSCAN and GPL need. >8370 is kept: the disk controller set it.
- A card left paged in is switched off, not reset: the HFDC needs its power-up routine after a reset, and fails with error 6 without it.
- **GPLLNK** returns through the GPL that started the program. It needs the console ROM's return address from the XML instruction at >2030 (>061C; >0610 in the 99/4, found by `xmlReturn`), and the GROM address after the Editor/Assembler's XML >21 (>6892).
- **B \*R11** goes back to the Editor/Assembler's menu when it's inserted. Otherwise it reaches a `BLWP @>0000` in USRWS's last two registers, which restarts the console.

## Symbols

`Emulator/AssemblySymbols.swift`: `SymbolFile` reads xas99's listing (`-L`, best with `-S`) or `-E` file and finds its base address; `SymbolTable` is what the debugger shows. `ObjectFileModel` keeps the last program and its files, and rebuilds the table; `SymbolTable.current` is a locked copy for the CPU thread (breakpoint hits). Test: `tests/assembly-symbols/`; the parser and relocation alone: `tools/object-loader-check/run.sh`.

**Loading.** Files picked, opened or given to `load_object` with the program; else `NAME.lst`, `.sym` or `.equ` beside each module's file, where the sandbox allows (no question is asked); or Emulator > Load Symbols…. A program loaded from the Disk Explorer has only its DEFs until then. A symbol problem never stops the program loading. Recent programs are remembered without their picked symbol files.

**Relocation.** A listing's addresses count from its module's start. The module with the file's name is tried first, then all of them, and it must match: every byte the listing shows (but those marked `r` or `e`, which linking changes), and any DEF of the same name. So a stale listing is refused, and a renamed one still finds its module. An `-E` file has no bytes, so only its name and DEFs tell; if several modules fit, it's refused. Without a program, only a file with no relocatable symbols loads (an AORG cartridge).

**Listing.** Labels come from the source column, so local labels (`!`) show too. The `-S` table corrects them: a label alone on a line has no address in the listing (it gets the next line's), and XORG code is listed where it's loaded, so its labels come only from the table. Sources assembled together are listed each from >0000, though linked one after another. Labels in a bank (`BANK 1`) are left out, since several share an address.

**Console ROM.** `SymbolFile` also reads the TI assembler's listing (its columns are moved to xas99's; the four-column symbol table follows END). It was written for, and only tested with, `con4ar0.txt`, TI's 99/4A console source, which isn't committed; relocatable listings from TI's assembler are untested. A listing with only bytes below >2000 is the console's (`isConsole`): it's checked against the ROM fitted, not a program, and 1 byte in 256 may differ (TI's source differs from the 99/4A's ROM in 8 of 8,191 bytes, at >049A and >0918, and from the 99/4's in 3,423). `ObjectFileModel.consoleFiles` keeps it when a program loads, and its security-scoped bookmark (`ConsoleSymbolBookmarks`) reads the file again at launch (`restoreConsoleSymbols`): an edited listing shows its new labels, and an unreadable one is skipped but stays remembered until another listing is loaded or Remove Symbols; `consoleROMChanged` hides or shows it when the model or ROMs folder changes. Its names are looked up after the program's. Its EQUs name operands only in the console's own code, since a program may use the same scratchpad word for something else, and its labels never replace immediates or indexed offsets, which are far more often small numbers (so `@ITAB(R4)` shows as `@>0C36(R4)`).

**What shows.** Labels replace any operand with their address, immediates too (LI, AI, CI, LWPI; ANDI, ORI and LIMI take no addresses). An EQU number, or a port or utility the program REFs, only names an address operand (`@VDPWA`), so `COUNT EQU 5` never replaces `LI R0,>0005`. In an `-E` file, an absolute name is a label only where the program has code or data. `LOOP+4` stays inside the program. Local labels used more than once show, but can't be typed.

**Not covered.** Other assemblers' listings, the GPU disassembly, the Module Explorer, and saved states, which don't hold symbols (a restore leaves the labels as they were).
