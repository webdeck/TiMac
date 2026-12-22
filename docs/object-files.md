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
