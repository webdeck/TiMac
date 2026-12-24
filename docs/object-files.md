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

**Listing.** Labels come from the source column, so local labels (`!`) show too. The `-S` table corrects them: a label alone on a line has no address in the listing (it gets the next line's), and XORG code is listed where it's loaded, so its labels come only from the table. Sources assembled together are listed each from >0000, though linked one after another. For labels in a bank (`BANK 1`), see **Banks**.

**Asm994a and A99.** `SymbolFile.Columns` moves their listings to xas99's columns for `readListing`: each word is on a line of its own with the line's number, an EQU's value is beside address 0000, and BSS and EVEN show a 0000 that isn't there. Asm994a's `'` marks a word the linker changes, as xas99's `r`. A word at an odd address is the bytes from there on (`BYTE` lists), and a DEF's other names give their values on lines at address 0000. Its table (`------ Symbol Listing ------`, `ABS:`/`REL:`, whole names last) replaces the source's names, and its register equates are left out. Checked with five real Asm994a listings: `ROM-4A.lst` has all 8,192 bytes of the 4A's ROM, and `TPILOT4_ListingFile.lst` all 9,275 of `TPILOT4.obj`. A99's was tested with one absolute listing: whether it marks relocated words isn't known. Winasm99 is an older name of Asm994a's; no listing of it was found, so its heading is a guess.

**GenASM and GenLINK.** From GenASM 1.03 and GenLINK run under MDOS 7.46; none of these has code to check memory by, and a TIFILES copy works as well (`ObjectLoader.lines(ofTIFILES:)`).

- `readGenLINKDebug`: the binary DIS/VAR file of GenLINK's `DEBUG` (after the `ADD`s; before them it's empty). Records of address, line, file and type words and a counted name, an empty record, then file numbers and names. Addresses are the linked ones. Nothing marks an EQU's number, so a value under >0400, where GenLINK's default block starts, is taken for one.
- `readGenLINK`: the `LIST` file with `SYMTAB`'s table, DEFs only.
- `readGenASM`: the list file's `Symbol listing:` (flag `S`): value, `A` if absolute, `D` or `R` for DEF and REF. Its addresses are relocatable, so it needs a program loaded by Load E/A Program, assembled with `O`.
- GenASM 1.03 can split a debugger record across two object records, and GenLINK then stops loading that file (`Improper record termination`). Renaming or moving a label avoids it.

**GCC.** `readELF` takes a linked file (machine >ABBA): the symbols, but not GCC's `L12`, and the bytes of the sections that aren't written to, which are checked like a listing's. Sections at the same addresses become banks, in the file's order; that is tested only with a made-up file. `ti99_cross_chase.elf` matches its cartridge in all 6,674 bytes. `readGCCMap` reads a linker map as Classic99 does, tested with real ones from tms9900-gcc 14.2.0 (patch 2.10, binutils 2.44; 8-digit addresses) built from `tests/assembly-symbols/gcc`: every global symbol matches the `.elf`'s. The 16-digit columns of the older binutils 2.19.1 are tested only with made-up text. Static functions aren't in a map, only in the `.elf`. C++ functions lose their arguments (`game::draw(char const*, int)` is `game::draw`), so overloads share a name; the `.elf` has them mangled. No line numbers (DWARF) are read.

**Console ROM.** `SymbolFile` also reads the TI assembler's listing (its columns are moved to xas99's; the four-column symbol table follows END). It was written for, and only tested with, `con4ar0.txt`, TI's 99/4A console source, which isn't committed; of its relocatable listings only a cartridge's (below) is tested. A listing with only bytes below >2000 is the console's (`isConsole`): it's checked against the ROM fitted, not a program, and 1 byte in 256 may differ (TI's source differs from the 99/4A's ROM in 8 of 8,191 bytes, at >049A and >0918, and from the 99/4's in 3,423). `ObjectFileModel.romListings` keeps it when a program loads, and its security-scoped bookmark (`ConsoleSymbolBookmarks`) reads the file again at launch (`restoreROMListings`): an edited listing shows its new labels, and an unreadable one is skipped but stays remembered until another listing is loaded or Remove Symbols; `romsChanged` hides or shows it when the model, ROMs folder or cartridge changes. Its names are looked up after the program's. Its EQUs name operands only in the console's own code, since a program may use the same scratchpad word for something else, and its labels never replace immediates or indexed offsets, which are far more often small numbers (so `@ITAB(R4)` shows as `@>0C36(R4)`).

**Console GROMs.** A listing whose first 4 KB has `GPL ASSEMBLER ` is read by `readGPLListing`: one text file of all six sections (Monitor, Cassette, EDIT-HC, PSCAN, FLMGR, EXEC), consolidated from scans of TI's printout, which isn't committed. Columns: GROM address, up to 3 code bytes (or an EQU's value, without an address), line number (13), source (19); a row without a line number has more code of the line above; `;` lines and the cross-references are skipped. Each section (the heading's first word after the assembler's name that isn't its version) has its own names, of which 6 characters count.

- It's a second table, `SymbolTable.currentGPL`, since GROM addresses overlap the CPU's. `BreakpointKind.location` and `address(of:)` choose the table. It's kept, remembered, hidden and removed with the console ROM's.

**xga99.** `readXGA99Listing` reads its `-L` listing. Columns: line number (4), GROM address (5), one code byte (10), source (14); the other bytes are on lines of their own. The bytes and labels come from the lines, the values from the `-S` table, which has no local labels (`!`) and doesn't tell an EQU from a label. Without it, a label alone before a GROM or AORG and an EQU of an expression are left out.

- From line 10000 the number has 5 digits, and xga99 writes a BR's or BS's byte a column early.
- Its CPU RAM addresses are the CPU's (`@>8310`), but the code's and `GPLDisassembler`'s count from >8300, so `gplNames` converts them; `V@` is VDP RAM and `G@` a GROM address. Names it defines itself (`FAC`, `PAD`) aren't in the listing, so they show as numbers.
- An `-E` file is refused: it has no code for `isListed`, and would pass for xas99's. It's told by its upper-case `NAME:` and an `EQU` without xas99's flags.
- The GROMs it describes are the console's or a cartridge's, as for TI's listings.

**Cartridges.** A listing with bytes only at >6000->7FFF, or a GPL one only at >6000 and up, is a cartridge's (`isCartridge`). It joins `romListings`, so it's remembered under the same key, and shows while `MemoryBus.module` matches: `romsChanged` runs after `loadModule` swaps the module, and when a FinalGROM 99 or StrangeCart image is selected.

- A TI listing with `RORG >6000` marks every label relocatable, but runs only there: `placeCartridge` makes it absolute.
- `ObjectFileModel.placed` reads the module's `inspectionBanks`. A ROM's listing goes through `romBanks` instead (see **Banks**). GROMs are compared together, half may differ, as for the console's, and `isListed` still checks each label.
- Names are looked up in the program, then the cartridge, then the console. EQUs name operands only in their own ROM (`firmwareEquates`, by 8K block).
- A cartridge's GROM addresses are often its ROM's too, so an immediate that the listing has an EQU for gets no label. An address with several names shows the first in the listing (`SHFRET EQU $`, not `SCANKY` on the next line).
- Tested with Parsec's source, two text files made from a scan of its printed listing, which aren't committed: 790 ROM and 282 GROM symbols. The ROM text assembles to the cartridge's bytes.
- The Module Explorer's disassembly shows them in any bank, selected or not: ROM labels are those of the bank shown, and GROM labels are checked against it.

**Banks.** xas99's `BANK n` puts code and labels in a bank (`Symbol.bank`, `SourceLine.bank`, `SymbolFile.bankBytes`), through any AORG, RORG or XORG until the next BANK; the `-S` table and the `-E` file mark them `b>01`. `BANK ALL` code has no bank.
- `SymbolFile.romBanks` finds the listing's bank in each of the cartridge's ROM banks by its code (1 byte in 256 may differ): the same number first, then any, so inverted boards and images that repeat their banks work. Every bank of the listing has to be somewhere; a ROM bank with none has no labels. ROM that's always there (half of `paged12k`, `paged7`, MBX) belongs to each bank. Numbers are `currentRomBank`'s, from `Module.romBankNumber`.
- A listing without BANK that matches only some ROM banks is of those alone (`ofOneBank`): banks assembled separately, each with its listing.
- An `-E` file has no code, so its bank numbers are taken as the cartridge's.
- `SymbolTable` keeps a whole table for each different bank. `SymbolTable.all` has them, and `current` is the one for the bank selected now, so the explorers, `state` and breakpoint hits follow it. A bank the listing doesn't have keeps the labels in RAM. `hasSource` and `isEmpty` are the same in every table, so that windows don't change their layout as a program switches banks.
- `find` gives a label's bank, which breakpoints take over, in the Breakpoints window and from MCP. `peek` and `poke` refuse a label whose bank isn't selected. A breakpoint without a bank shows only a label that's right in all of them.
- An operand is named from the bank selected: `BL @x#work1` in shared code shows `@work0` while bank 0 is in. So is the previous instruction in the CPU Explorer.
- Banks outside >6000->7FFF (SAMS pages) are left out: only the program knows which page is which. GROM listings have no banks.
- Operands take the name their own source line uses (`gplOperand`): `>4A` is FAC in one line and a number in the next, and a dozen names share it. So `@FAC+2`, `RAM(@VARW)` and immediates such as `OFFSET+32` are never guesses. Other code (a cartridge's) gets only the label that a branch, CALL or MOVE from ROM goes to.
- The GROMs can change at any time (GROM Explorer edits, Grommy2 banks, GRAM Kracker, StrangeCart), so a label shows only where the listing's next 4 bytes are what the GROMs hold (`isListed`). Loading needs half the bytes to match: all 17,158 match the 99/4A, 80% the 4QI, 12% the 99/4.
- `tools/object-loader-check/run.sh -gpl <listing>` checks every label against the cross-references (`-v` prints each line's disassembly beside its names).

**Source lines.** Every listing reader also fills `SymbolFile.source`: a `SourceLine` per statement, with the lines before it that make no code in `above` (40 at most). `SymbolTable.sourceLine(at:read:)` gives one while memory holds the listing's bytes (words the linker changes aren't compared), so overwritten or other code shows as disassembly. DATA, BYTE, TEXT and BSS of 9900 code aren't compared, since programs change them. Lines in a DORG or a `BANK n` are left out, as their labels are.

- `DisassemblyLine.listing` builds the explorers' rows: a statement is one row whatever its length, and what has no source is disassembled up to the next statement. The rows, `above` included, add up to `disassemblyLines`, with blank ones to fill, so the window's height stays. The Memory and GROM Explorers are wider while it shows. Lines longer than any of the views scroll sideways (`ListingScroller`).
- A BSS lists no bytes: its size is up to the next statement, or its number at the end.
- `TMS9900ViewModel.sourceLine` and `GPLViewModel.sourceLine` are the CPU and GPL Explorers' row: nil without a listing (no row), empty where there's no line (the row stays). MCP `state` has `Source` and `GPL source` lines.

**What shows.** Labels replace any operand with their address, immediates too (LI, AI, CI, LWPI; ANDI, ORI and LIMI take no addresses). An EQU number, or a port or utility the program REFs, only names an address operand (`@VDPWA`), so `COUNT EQU 5` never replaces `LI R0,>0005`. In an `-E` file, an absolute name is a label only where the program has code or data. `LOOP+4` stays inside the program. Local labels used more than once show, but can't be typed.

**Not covered.** The line numbers in GenLINK's debugger file, GCC's source lines, the GPU disassembly, the GPL Explorer's subroutine stack, and saved states, which don't hold symbols (a restore leaves the labels as they were).
