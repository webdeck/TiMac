# P-Code card

The TI P-Code card (UCSD p-System IV.0, build B3h), `TiMac/Emulator/PCodeCard.swift`, ported from MAME `bus/ti99/peb/pcode.cpp` (LGPL-2.1+). One setting, `PCodeCardEnabled` (default off): Settings > Emulator > **P-Code card**, or the MCP tool's `set`. Both go through `SettingsModel.setPCodeCardEnabled`, which resets the console; Settings asks first. It needs `ti99_pcode.zip` (`docs/roms.md`), 32K and a disk controller.

## Hardware

- **CRU >1F00, fixed, write-only.** Bit 0 pages the card in. The other latch bits are decoded from A8, A13 and A14, so the ROM bank (Q4) is at R12 + >80 and the LED (Q7, by MAME's comments) at R12 + >86. The LED is only named in the CRU Explorer.
- **ROM, 12K:** >4000->4FFF fixed, >5000->5FFF one of two banks.
- **GROM, 8 x 6K**, behind the card's own ports: read data >5BFC, read address >5BFE, write data >5FFC, write address >5FFE. Its address, prefetch byte and flip-flop are separate from the console's. Reads of >5FFC/>5FFE give ROM. The top 2K of each 8K reads as on any 6K GROM (`docs/roms.md`); p-code crosses it with a `JPL`.
- **Wait states:** the console's GROM costs scaled from their 447 kHz clock to the card's 375 kHz (`tests/access-timing/`; a `shortcut:`; MAME follows the GROM's READY line). Boot to the command line takes 25 to 40 s of emulated time, with a disk in the drive.

## Using it

- **A TIPI below the disk controller hides the disks.** The p-System finds a disk by calling sector I/O (subprogram >10) down the DSR chain in CRU order. A TIPI at >1000 answers first, so the p-System reports `Can't find SYSTEM.FILER`. Put the TIPI at >1200 or above, or turn it off.
- The p-System looks for disks at start-up. After inserting one later, use I(nitialize.
- The date on the welcome screen is the boot volume's: its directory header, block 2, bytes 20-21.
- H(alt returns to the TI title screen.
- Every disk controller works (TI, CorComp, CorComp Rev A, Myarc DDCC-1, HFDC): boot, and the Filer's `L #4:` (DSK1 is unit #4, DSK2 #5).
- Keys typed during start-up, or while a program loads, are lost: wait for the prompt (`wait_for_text`).

## Disks (`HFDC/PSystemVolume.swift`)

A 512-byte block n is sectors 2n and 2n + 1. The directory is in blocks 2-5: 26-byte entries, entry 0 the volume. A TI p-System disk also has a TI volume block, whose one file `PASCAL` covers the volume. `TIDiskCatalog.read` looks for a p-System directory first, and it must be valid in every entry, so no other disk is taken for one. With `TIDiskCatalog.isPSystem` the Disk Explorer offers Import Files, Rename and Delete (`PSystemVolume.importFile`, `renameFile`, `deleteFile`), but not New Directory, Protect or Export as TIFILES, since there's no FDR. They rewrite the directory sectors (4-11, and 12-19 too when the volume keeps a duplicate in blocks 6-9). Delete removes the entry and moves the later ones up, as the Filer does; import takes the first gap that fits (no K(runch), names are upper-cased (1-15 characters, no spaces or `$ = ? , :`), and rows are matched by name too, since entries share directory sectors. Import takes any file: `.txt`, `.pas` or `.text` without NUL bytes is converted to a text file named `NAME.TEXT` (`PSystemVolume.textFile`: a zero 2-block header, 1K pages of whole lines, leading spaces as >10 and 32 + count, tabs to 8 columns); anything else is copied as is, typed Code or Text by its suffix, else Data. Checked by `tools/pcode-check` (import, replace, rename, delete, gap fill) and, in the app, by the Filer's list and the Editor (a 2-page file reads whole, across the page break). A 15-page (14K) file gives the Editor's `Buffer overflow` after it reads every page: that's the Editor's buffer, not the file. The Catalog's FDR column holds the directory sector.

Text files: two header blocks, then lines ending in >0D, with >10 and a byte (indent + 32), and NULs filling each 1K page.

Code files: a chain of segment dictionary blocks, then the segments. Each is listed by procedure as p-code, or as TMS9900 code when DATASIZE is complemented. Both byte orders are read (`SYSTEM.COMPILER` on the FORTRAN disk is low byte first). Some segments aren't valid code on the disks we have (RECOVER.CODE's last block is filler) and say so.

## p-code (`HFDC/PCodeDisassembler.swift`)

Mnemonics and operand formats are TI's ("UCSD p-System Internal Architecture", April 1983, appendix B), checked against the sundog interpreter. They agree, but for names (`UJPL`/`JPL`, `CLP`/`CPL`, `DUP2`/`DUPR`), the six real-number opcodes sundog lacks (>BE->BF, >C0->C3), and `LDCRL`, which takes a B operand.

- **Segment:** word 0 the procedure dictionary (word offset), 2 the relocation list, 4-11 the name, 12 the byte order word, 14 the constant pool. The dictionary counts down: procedure n's pointer is n words below it and points to DATASIZE; EXITIC is the word before, and code starts after it. A procedure ends at the next header, the constant pool or the dictionary, whichever comes first (assembly routines added by the Linker follow the pool).
- **Check:** `tools/pcode-check/run.sh <disk images> [GROMs as one 64K .bin]` asserts known encodings and that every p-code procedure decodes exactly to its end.

## p-Code Explorer (`⇧⌘P`, `PCodeView`, `PCodeViewModel`)

The card loads the interpreter (PME) into RAM: opcode table at >2DB2, and the fetch loop at >8300 (`PME.fetchPC`), in the workspace at >8380. It copies in one of two loops, for CPU RAM or for a port, and both start each instruction at >8300, so `TMS9900CPU` records the p-code PC there when WP is >8380 and the card is on.

| Register | Holds |
|---|---|
| R8 | p-code PC |
| R9 | The current activation record |
| R10 | Stack pointer |
| R12 | >8300: every opcode ends `B *R12` |
| R13 | Where the code is: >0000 CPU RAM, >8800 VDP RAM, >5BFC the card's GROMs, >98xx console GROMs (the table at >2CFA) |

**Step** runs to the next fetch. With no fetch to come (the keyboard wait is TMS9900 code), it runs on until one comes (usually the next keypress) and pauses there, or until Pause.

**Step Over** (`stepOverPCode`) is for calls (`PCodeDisassembler.isCall`), at a fetch. It runs until a fetch where R9, the activation record, is back at the caller's or above it (an `EXIT` past the caller). It doesn't compare addresses, because the p-System can move or reload the caller's code during the call. A fetch of the same call is skipped: the interpreter runs the call again after reading its segment from disk. Breakpoints stop it early.

**Breakpoints:** kinds `pcodePC` (18) and `pcodeGROMRead` (19); see `docs/breakpoints.md`.

The segment and procedure are found by looking back from the PC for a segment header that has a procedure there (`PCodeSegment.containing`). The header's name must be in capitals, digits, `_` or spaces: without that, chance bytes passed for headers. `tools/pcode-check` looks up every GROM address.

The GROMs are the Memory Explorer source **P-Code GROM** (`PCodeGROMView`), one 64K page so that offsets are GROM addresses; its Disassembly is p-code, from any byte. The Heat Map has the same space under Banked.

Saved states hold the ROM bank and GROM state (`MemoryBus.SavedState.pcodeCard`, optional).
