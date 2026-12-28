# Breakpoints

The Breakpoints window (⇧⌘B, `BreakpointsView`, `BreakpointsViewModel`) lists address breakpoints and the "Break on" checks. The model and every check live in `Emulator/Breakpoints.swift`.

## What a hit does

- **When the CPU stops.** A PC breakpoint stops before its instruction runs; the run loop checks `pc` first. Any other hit sets `stopRunning` (`TMS9900CPU.stopAtBreakpoint`), so the instruction that made the access finishes first.
- **What the windows show.** The run loop's exit block decodes the next instruction (PC rewound, as when paused). The CPU Explorer then shows the triggering instruction as the previous one, and the next as current. `AppModel.showBreakpointHit` opens the Breakpoints window, then the CPU Explorer, which ends up key. The window opener is `openWindowAction`, set in the emulator window's `onAppear`.
- **The hit in the Breakpoints window.** It's highlighted: a red arrow and the selection on a breakpoint's row, or a red row for a check. A line under the table describes the access, with the value read or written and the instruction that made it, for example "Wrote >0F to >8379 by >0AAC AB R14,@>8379". Resuming clears all of it (`resume()` calls `Breakpoints.clearLastHit()`), and drops the selection if it is still the hit row.
- **Values.** The hit text shows a byte or word as accessed, a VDP or GROM byte, the bits a CRU instruction moved, or the new interrupt mask. Memory, VRAM, GROM and CRU reads are checked after the read, once the value is known (`MemoryBus.readWordUnchecked`, `TMS9901CRU.readBitUnchecked`). A hit only stops the CPU after the instruction, so the order doesn't change anything.
- **No hits while stepping or paused.** `hit()` requires `cpu.isRunning`, so Step never stops or counts. Resume skips a PC breakpoint at the resume address once (`skipPCBreakpoint`).
- **Hit counts.** They're runtime only. Every emulator reset clears them (`resetInternal`). Editing anything but a breakpoint's On box clears its count.
- **New rows start off.** + adds a PC breakpoint at the stopped PC with On unchecked, so it can't fire before it's fully defined.
- **One stop per instruction.** All hits in one instruction are counted. The first is the one described. The run loop still takes an interrupt after the hit instruction before it stops, so a LIMI 2 hit stops at the start of the ISR and also counts the ISR's change back to 0.

## Breakpoint fields

| Field | Meaning |
|---|---|
| Address | Every kind but interrupt mask change. PC, word and CRU addresses round down to even; PC and word max >FFFE. VRAM addresses have 5 digits, to >2FFFF (a V9938's 192K), whatever the VDP; `Breakpoint.address` is a `UInt32` for them. A VDP or sound register, a V9938 palette entry or command, or a speech command, is a decimal number after "#" (#7), as in the hit text |
| Label | PC, CPU memory, GPL PC and GROM kinds only: the address as a label of the program loaded, `LOOP` or `LOOP+4`, or for GPL PC and GROM of the console's or cartridge's GROM listing (`docs/object-files.md`, **Symbols**). Typing one sets Address; an unknown one changes nothing. Not saved: the JSON has only the address. Hit text shows labels too |
| End | Optional, inclusive: a range from Address. Not for interrupt mask. A PC range stops at any instruction that starts in it (so resuming inside it stops at the next one). Kept ≥ Address; a CRU range covers at most 16 bits (End ≤ Address + 30) |
| Value | Optional: hit only when `(value read or written & mask) == (Value & mask)`. Every kind but PC. 1 hex digit for the interrupt mask, 2 for bytes (byte memory, VRAM, GROM, VDP register), 3 for a sound register or a V9938 palette color (>RGB, 0–7 each), 4 for words and CRU |
| Mask | Optional, all bits when empty; only with a Value |
| Bank | PC and CPU memory kinds only. + fills it with the stopped PC's bank when it has one |

All columns sort; an empty optional field sorts first. The fields are optional in the saved JSON, so settings saved before them still load.

## Hooks (all under the CPU lock, on the CPU thread)

Every hook is `if Breakpoints.shared.isArmed { ... }`, one Bool load when nothing is on.

| Hook | Where |
|---|---|
| PC | the run loop in `TMS9900CPU.resume()` |
| GPL PC | `checkPC`, when the PC is >0078 (the interpreter's fetch): tests `MemoryBus.gromReadAddress`, in GPL mode only on a Geneve. No value or bank. See `docs/gpl-explorer.md` |
| MDOS call | `checkPC` at >0080 in a task's header page (`isAtMDOSCall`); address = library and opcode, a PAB's for I/O calls (`docs/mdos-explorer.md`) |
| MDOS task switch | `TMS9900CPU.mdosReturned`, after the `RTWP` at >00AA to another task than the last; address = its header page |
| p-Code PC | `checkPC`, when the CPU is at the p-System interpreter's fetch (`isAtPCodeFetch`): tests R8. `bank` is the memory the code is in (`PCodeLocation.Memory`: 0 CPU RAM, 1 VDP RAM, 2 P-Code GROM, 3 console GROM; a picker in the Bank column, cleared when the type changes). No value. See `docs/pcode-card.md` |
| P-Code GROM read | `PCodeCard.readGROM` data reads, the byte the read returns. The card's GROMs have their own ports, so GROM/GRAM read never sees them. No write kind: they are ROM |
| BASIC line, BASIC variable write | `checkPC`, when the PC is a line start (`BasicDialect.atHook`: the console ROM's, or XB's in its cartridge ROM); a variable write is noted by `vramWrite` (or `memoryWrite`, for XB's values in the 32K) and tested at the line done return, or the next line start. The Geneve's ABASIC has its own path (`checkABasic`, `noteABasicWrite`), by physical address, tested after each statement. See `docs/basic-explorer.md` |
| Interrupt mask change | the run loop compares `st.getInterruptMask()` before and after each instruction, and again after it takes a reset, LOAD or interrupt (`checkInterruptMask`); `executeIdleStep` does the same. Covers LIMI, RTWP and interrupt entry with no hook in each |
| ROM/RAM read | `MemoryBus.readByte`/`readWord`, before the scratchpad remap |
| RAM write | `MemoryBus.writeByte` (after the read-before-write merge) / `writeWord`, before the scratchpad remap |
| VRAM read/write, VDP register | `MemoryBus.mappedRead`/`mappedWrite` at >8800/>8C00 |
| V9938 palette write, indirect register write | `MemoryBus.watchV9938Port`, from `mappedWrite` at >8C04 and >8C06, before the core gets the byte. The palette one hits on the second byte (`timac_v9938_palette_latch` has the first), with entry R#16 (raw value 26) |
| V9938 command | `watchV9938Register`, when R#46 is written, directly or indirectly (raw value 27). `V9938Registers.commandDescription` reads the coordinates from R#32–R#45 |
| Sound register write | `MemoryBus.mappedWrite` at >8400, after `TMS9919Sound.writeByte` decodes the byte |
| SID register write | `SIDMaster99.write`, from `MemoryBus.writeWord` for >5800->5FFF while the card is on and selected (a word is two hits, low byte first) |
| FORTi register write | `FORTi.write`, from `MemoryBus.mappedWrite` after the console chip's write, for >8400->87FF with A15 low and a chip bit set while the card is on; register and value as decoded by the lowest chip selected (raw value 25) |
| Speech command | `MemoryBus.mappedWrite` at >9400, from the `SpeechWrite` that `TMS5220Speech.writeByte` returns (Speak External data bytes aren't commands) |
| GROM read/write | `MemoryBus.readGROM`/`writeGROM` data accesses |
| CRU read/write breakpoints | `TMS9900Instruction.cruBreakpoints` after SBO, SBZ, TB, LDCR and STCR, once per instruction |
| CRU checks | `TMS9901CRU.readBit`/`writeBit` (raw address), per bit |
| Invalid instruction | `TMS9900Instruction.invalidInstruction()` |
| Unsupported instruction | the RSET, CKON, CKOF and LREX executors in `TMS9900Instruction` |

### Rules for the hooks

- **Data reads only.** A read counts only with an instruction (so debugger peeks and `writeByte`'s read-before-write are excluded), and not while `MemoryBus.isFetching`. That flag covers instruction fetches and `TMS9900Instruction.readUnusedOperand`: the operand reads the TMS9900 makes and throws away (MOV/MOVB/CLR/SETO destinations, B/BL targets). Without it, every `MOVB R0,@>8C00` would read a write-only port.
- **Byte vs. word.** CPU memory has byte and word breakpoint kinds, and each catches both access sizes:
  - a byte breakpoint hit by a word access compares each byte of the word that is in its range;
  - a word breakpoint hit by a byte access compares the whole word holding the byte. For a write that's the word after the merge; at mapped I/O (>8400–>9FFF, no read-before-write) the other byte is 0.
- **Bank.** PC and memory breakpoints take an optional bank:
  - at >6000–>7FFF, the cartridge ROM bank (`Module.currentRomBank`: the board's `romPage`, FinalGROM's `bank`, or the plain module's bank);
  - in SuperAMS RAM, the SAMS page;
  - empty means any bank;
  - outside banked memory the bank is ignored.
  - A hit in banked memory names the bank, for example "Read >12 from >6000 (bank 1)" or "PC reached >6010 (bank 2)".
- **VRAM address.** It comes from `vdp.address`:
  - a data write goes to it;
  - a data read returns the byte prefetched one behind it.
  - On a V9938 it's the physical address (R#14 and the planar order of Graphic 6 and 7 applied, `VDP.dataPortAddress`), as in the VDP Explorer's VRAM tab, `peek` and the heat map.
- **The V9938's command engine** writes VRAM without the ports, so VRAM breakpoints and the heat map don't see its bytes. The command breakpoint is there for that.
- **GROM address.** A data read returns the byte prefetched earlier. `MemoryBus.gromCurrentByteAddress` records where it came from. Working it out from the address counter got the 8K page wrong after the address was set to a page's last byte. For example, the console's start-up GROM reads were reported at >1FFF, past the end of the GROM.
- **VDP register writes.** `MemoryBus` keeps its own two-byte latch (`vdpLatchedByte`) so it works for every VDP. The PICO decodes in C. The register number is `& 0x07`, or `& 0x3f` for an unlocked F18A or a V9938 (which ignores a second byte of 11xxxxxx). A system reset clears the latch with the VDP (`forgetVDPLatch`); a reset between two bytes used to shift every later pair by one.
- **CRU addresses** are shown and entered as R12 values (bit × 2).
- **CRU values.** A CRU breakpoint's value holds its range's bits, the range start in bit 0 (LDCR/STCR order). Only the range bits the instruction moved are compared; the others are don't-care. With a Value, the instruction must move at least one masked bit. The hit names the transfer, for example "Wrote >0005 to CRU at R12 >0024 (3 bits) by >033C LDCR R1,3".

## Sound register writes

- **Address** is a register number, #0–#7, as for VDP registers: 0, 2, 4 tone 1–3 periods; 1, 3, 5, 7 attenuations; 6 the noise control.
- **Value** is the register's new value after the byte, not the byte: 10 bits for a period, 4 for an attenuation, 3 for the noise control. A period takes two bytes, a latch byte (low 4 bits) and a data byte (high 6). Each byte is a separate write, so a Value of >1AB matches only once the whole period is written. The latch byte alone gives the old high bits with the new low ones.
- **Hit text**, for example "Wrote >1AB to sound register 0 (tone 1 period) by >025C MOVB R2,*R3+".
- **Tested**: XB `CALL SOUND(100,262,0)` stopped on #0 with value >1AB; `CALL SOUND(100,440,0)` didn't.

## Speech commands

- **Address** is the command, bits 4–6 of the byte: #1 Read Byte, #3 Read and Branch, #4 Load Address, #5 Speak, #6 Speak External, #7 Reset (#0 and #2 are NOPs on the TMS5200).
- **Value**: the VSM address for Speak (where speech starts, after the five Load Address nibbles), the byte read for Read Byte (0 when the read waits for speech to end), and the low nibble for the others.
- **Hit text**, for example "Speak at VSM >351A (HELLO) by >025C MOVB R2,*R3+": the word comes from the speech ROM's index.
- **Tested**: XB with kind 15, #5, value >351A: `CALL SAY("YES")` didn't stop, `CALL SAY("HELLO")` did.

## MBX breakpoints

Kinds 20 (MBX PC), 21 (MBX read), 22 (MBX write) and 23 (MBX command). Addresses are the 6809's; a command's Address is its number (`MBXLinkLog.commandNames`, `docs/mbx.md`). A hit opens the MBX Explorer, not the CPU Explorer.

- **PC** stops before the instruction. **Read** and **write** stop after the one that made the access, and take a Value and Mask. Opcode and operand fetches, peeks and explorer edits don't count.
- **Command** stops at the firmware's dispatch, after the command's code has arrived and before its fields have.
- The 6809 stops in the middle of a TI instruction's time, so the TI is up to one instruction ahead. The rest of that time runs on resume.
- **Hit text**, for example "MBX wrote >FF to >3FFE by >E014 STA   ,X+".
- **Tested**: a power cycle with a write breakpoint at >3FFE stopped in the RAM self-test; #17 (Start Speech Data) stopped in Championship Baseball.

## BASIC breakpoints

Kinds 16 (BASIC line) and 17 (BASIC variable write), detailed in `docs/basic-explorer.md`. Kind 16's Address is the decimal line number (1–32767). Kind 17 has no address; its own optional fields are `variable` (`X`, `A$`, `A`, `A(3)`), `condition` (`BasicCondition`), `number` or `text`, and `low`/`high` with `lowInclusive`/`highInclusive`. The Breakpoints window shows the variable in the Address column and the condition as a link in the Value column that opens `BasicConditionEditor`. A write is noted when it happens and tested when its line is done, so the hit names the line that wrote it and the CPU stops right after it.

## Checks

On a Geneve only the checks that don't depend on the TI's memory map, ports and 9901 apply (`BreakpointCheck.appliesToGeneve`); the others stay chosen but are disabled in the window and never hit. **Write to read-only ROM** means the boot ROM's pages and a protected cartridge (`GeneveBoard.isReadOnlyMemory`).

- **Write to read-only ROM:**
  - console ROM (<>2000);
  - a plain one-bank cartridge (`Module.isUnbankedROM`).
  - Bank-switched cartridges and boards are skipped: their ROM writes switch banks.
  - DSR ROM at >4000–>5FFF, unless the SAMS mapper is visible: each card's `DSRMemoryPool.isWritable(offset)` says which bytes take writes. The default is none. TIPI: the odd bytes of its >5FF8–>5FFF ports. TI disk controller: the FD1771 write ports (`(offset & >1FF9) == >1FF8`). HFDC: tape, HDC write, clock and its RAM (>5000–>5FFF).
- **Unsupported instruction:** RSET, CKON, CKOF and LREX. They're valid TMS9900 opcodes, but the console has no hardware for them. RSET still clears the CPU's own interrupt mask.
- **Write to read-only GROM:** a GROM data write anywhere the module isn't GRAM (`CartridgeBoard.isGRAM`; FinalGROM 99 in GRAM mode).
- **Write to input-only CRU:** only console pins 16–31 in input mode. Writes to bits 1–15 set 9901 interrupt masks, so they're legal.
- **Duplicated CRU bit:**
  - a console address at >20 or above (the 32 bits repeat to >3FF);
  - or a `.mirrored` bit;
  - clock registers (clock mode, bits 1–15) count only for the >20+ repeat.
- **Reserved CRU address:** R12 >0800–>0FFE (bits >400–>7FF), between the console's 9901 and its repeats (>0000–>07FE) and the cards. >1000 isn't reserved: the TIPI uses it.
  - The write check skips console ROM code (PC below >2000): the console's DSR scan (>0AC8) starts at R12 >0F00 and its first pass does `SBZ 0` there to turn off the "previous card".
- **Reserved VDP register bits:** TMS9918A bits that must be 0 in R0–R7: R0 >FC, R1 >04, R2 >F0, R4 >F8, R5 >80, R6 >F8 (R3 and R7 have none).
  - Not checked while an F18A or PICO9918 is unlocked, where those bits may mean something.
  - Not checked for a register number of 8 or above as written (`numberWritten`, 6 bits). Locked, those land on R0–R7 (`& 7`), so the F18A unlock (>1C to register 57, twice) would read as a reserved bit in R1. The breakpoint still sees it as register 1.
  - The console's boot GPL writes its table of R0–R7 (00 20 F0 0E F9 86 F8 F7) with those bits set. Writes by console ROM code (PC below >2000) of a byte just read from that table are skipped: GROM >0451–>0458 on the 4A, >042A–>0431 on the 4QI, >0403–>040A on the 99/4 (`ConsoleModel.bootVDPRegisterTable`). `MemoryBus.gromCurrentByteAddress` has already moved to the prefetched byte, so the check uses it minus 1. Other GPL programs (XB, cartridges) are still checked.
- **Duplicate scratchpad:** >8000–>82FF.
- **Non-standard port:** anything in >8400–>9FFF other than:
  - >8400, >8800, >8802, >8C00, >8C02, >9000 and >9400;
  - the 16 GROM bases (each with a data and an address port), for reading >9800–>983E and for writing >9C00–>9C3E, even addresses only. The console scans them at start-up, and a module library (Review Module Library) is selected by its base.
- **Read-only/write-only ports:**
  - writes to the >8800, >9000 and >9800 blocks;
  - reads of the >8400, >8C00, >9400 and >9C00 blocks.
  - The console ROM reads >9400 and >8400 at >07A8 during start-up.
- **Read past end of GROM:** a GROM read at offset >1800 or above in its 8K slot (each GROM is 6K), except GRAM.
- **Read from unpopulated memory:**
  - >2000–>3FFF and >A000–>FFFF with no 32K or SuperAMS;
  - >6000–>7FFF with no cartridge;
  - >4000–>5FFF with no DSR selected and the SAMS mapper not visible.
  - Reads made by console ROM code (PC below >2000) at >4000–>5FFF are skipped. The console scans every CRU base for a DSR header at power-up and for each DSR call, and card interrupts too, so the check fired at every boot ("Read >00 from >4000 with no DSR selected by >0AEA CB *R2,@>000D", R12 = >1200).
- **Uninitialized RAM/VRAM:**
  - **The maps.** One bit per byte, set by CPU writes, VRAM data writes, and Memory/VRAM Explorer edits. They're allocated only while the check is on.
  - **What's tracked.** VRAM is all 192K of a V9938; a command's destination is marked written when the command starts (`forEachCommandDestination`). RAM tracks scratchpad and 32K by CPU address, and SuperAMS by physical offset. Cartridge and DSR RAM aren't tracked.
  - **When they clear.** On every BLWP to vector >0000, which is reset and software's soft reset (QUIT).
  - **Turning a check on mid-run** starts its map as all written, so it fires only after the next reset. Clearing it instead made everything written earlier fire, and a value that's only ever read fired every frame: the ISR reads GPL R14 (>83FC) with `AB R14,@>8379` but never writes it.
  - **Hits at power-up.** The console ROM reads uninitialized RAM (>837C, by `SZCB` at >006A, then registers such as >83CF and >83E1 by >07B2) and VRAM (>0000, >1000 and others at >0802 and >080A, as its GPL sizes and clears VRAM).
  - There's no uninitialized GRAM check: the only GRAM device, FinalGROM 99, loads its GRAM from an image. Raw value 10 was that check; `BreakpointSettings` decodes checks one by one and drops unknown ones.

## Saved settings

`BreakpointSettings` (the breakpoints and the checks) is JSON in the `Breakpoints` default (`SettingsModel.getBreakpoints`/`setBreakpoints`). `BreakpointKind` and `BreakpointCheck` raw values are saved: append new cases, don't reorder.

**Version.** The JSON has a `version` (`BreakpointSettings.currentVersion`, now 1). Raise it when old files need converting (a kind or check renumbered, a field's meaning changed), and convert in `BreakpointSettings.init(from:)`, which reads the version first. Adding a case or an optional field doesn't need it. A file without one is version 1. A newer version is refused ("saved by a newer TiMac") instead of read wrongly; for the saved setting, that means an older TiMac starts with no breakpoints and overwrites the setting on the next edit.

**Export… and Import…** (`BreakpointsViewModel.export`/`importFile`) write and read the same JSON as a `.json` file, breakpoints and checks together. Import replaces both, after asking when any breakpoint is defined or any check is on (no question under automation). A file that doesn't decode reports "Unable to import"; older files load, since the fields are optional and unknown checks are dropped. Breakpoints keep their saved `id`s. Test: `tests/breakpoints-export-import/`.

## Tested

In the app, with Extended BASIC:
- **PC:** stopped and highlighted, opened the CPU Explorer at that PC, survived a relaunch, didn't count while single-stepping, and its count cleared on Reset.
- **RAM write** at >8379: stopped on the boot clear loop, then on the ISR's `AB R14,@>8379`, value shown.
- **VRAM write** at >0000: "Wrote >80 to VRAM >0000 by >7B38 MOVB *R7+,@>8C00".
- **VDP register 7** with `CALL SCREEN(5)`: "Wrote >04 to VDP register 7 by >06B2 MOVB @>83E5,*R15".
- **GROM read** at >6000 on QUIT: "Read >AA from GROM >6000 by >067E MOVB *R13,R11".
- **VRAM read** at >02A4 while XB scrolled: "Read >B2 from VRAM >02A4 by >7B1A MOVB @>8800,*R7+". The CPU stored >B2 ('R') too, and the VDP address was then >02A6.
- **CRU write** at R12 >0024 and **CRU read** at R12 >0006 (before per-instruction matching): both stopped on the keyboard scan's LDCR and STCR.
- **Memory read with a bank** at >7000 in XB: `CALL PEEK(28672,A)` hit "Read >D2 from >7000 (bank 0) by >6FA4 MOVB *R3+,*R5+". With the bank set to 1, the same PEEK's bank-0 read was skipped, and only XB's own "Read >0004 from >7000 (bank 1) by >7042 CZC @>7000,R0" stopped.
- **PC with a bank** at >7042 in XB (`breakpoints` over MCP): bank 1 stopped at once with "PC reached >7042 (bank 1)"; bank 0 didn't stop through `PRINT 2`; no bank stopped in bank 1.
- **PC range** >7040–>7080, bank 1, in XB: `PRINT 1` stopped with "PC reached >7042 (bank 1)"; the window showed End for the PC row. Typed in the window (full-screen control), End 7091 became >7090 and 7000 (below Address) became >7040.
- **DSR ROM write:** a user ISR that turned on the card at CRU >1100 (the HFDC) and did `CLR @>4000` hit "Wrote >0000 to DSR ROM >4000 by >301A CLR @>4000". Changed to `MOV @>5FFC,@>5FFC` (the HFDC's buffer RAM), it stopped only on a RAM write breakpoint at >5FFC, and the check's count didn't move.
- **GRAM write** at >6000: a user ISR that saved the GROM address, wrote >00 to GROM >6000 and restored it hit "Wrote >00 to GROM >6000 by >3060 MOVB R3,@>9C00". "Write to read-only GROM" counted it too.
- **SuperAMS page as the bank** (8 MB, pass-through mode): a RAM write breakpoint at >A000, bank 10, hit `CALL LOAD(-24576,1)` with "Wrote >01 to >A000 (bank 10)". With bank 11 the same write didn't stop, and a PEEK showed it had landed.
- **SuperAMS in mapping mode:** a user ISR turned on the mapper (CRU >1E00 bit 0), wrote >2001 to register 10 at >4014 (page >120 = 288, byte-swapped), set mapping mode (bit 1), did `MOV R1,@>A000` with >1234, and went back to transparent mode. It hit "Wrote >1234 to >A000 (bank 288) by >3092 MOV R1,@>A000". The mapper register write didn't trip "Write to read-only ROM". With bank 10, about 240 of those writes ran without a stop, and a PEEK in transparent mode still read page 10's old bytes (2, 0).
- **Unsupported and invalid instruction:** a user ISR (>83C4) at >3000 with RSET, >0000, B *R11 stopped on both.
- **Unpopulated read:** fired on the power-up DSR scan before that was excluded (above).
- **Uninitialized RAM:** turned on at the title screen, it stayed quiet; QUIT then fired >837C at >006A again.
- **Hit counts:** a kind or address change cleared them (the window shows it once the CPU runs again).
- **Sorting:** the Address header sorted both ways; add and remove worked.
- The console booted to XB's `* READY *` with the port, GROM, CRU and instruction checks on and no hits.

Value, mask and range (XB after `CALL INIT`, SAMS on, breakpoints set from a temporary hook):
- **Byte write >A000–>A00F, value >55:** `CALL LOAD(-24576,1)` didn't stop; `CALL LOAD(-24572,85)` hit "Wrote >55 to >A004 (bank 10)".
- **Byte write >A010, value >01 mask >01:** >02 didn't stop; >03 hit.
- **Word write >A020, value >5500 mask >FF00:** the byte write `CALL LOAD(-24544,85)` hit.
- **Word read >A030, value >AB00 mask >FF00:** `CALL PEEK(-24528,A)` (a byte read) hit "Read >AB from >A030".
- **Byte read >83E1 hit by a word read:** "Read >61FF from >83E0 by >07AE SRA R0,8".
- **VDP register >00–>07, value >04 mask >0F:** `CALL SCREEN(5)` hit "Wrote >04 to VDP register 7". **VRAM write >0000–>02FF, value >AA:** `PRINT CHR$(74)` hit at >02E2, and again at >02C2 when the screen scrolled.
- **CRU write R12 >0024–>0028, value 5:** the keyboard scan hit "Wrote >0005 to CRU at R12 >0024 (3 bits) by >033C LDCR R1,3" (column 0 is scanned first and didn't stop).
- **CRU read R12 >0006–>0014, value 0 mask 1:** quiet with no key; `=` hit "Read >00FE from CRU at R12 >0006 (8 bits) by >0346 STCR R4,8".
- **Interrupt mask change, any value:** "changed from 0 to 2 by >0070 LIMI >0002" (count 2: the ISR taken right after). **Value 2:** only "from 0 to 2 by >0ABE RTWP" and LIMI 2, never the ISR's change to 0.
- The new columns showed and kept the values, with "Any"/"All"/"–" for empty fields.

Reserved checks (all three on from power-up): no hits through boot and XB start once the DSR scan and boot table were excluded. A user ISR at >3000 (`LI R12,>0800`, `SBO 0`, `TB 0`, then >F8 and >86 to >8C02) hit "Wrote 1 to reserved CRU bit at R12 >0800 by >3004 SBO 0", "Read 1 from reserved CRU bit at R12 >0800 by >3006 TB 0" and "Wrote >F8 to VDP register 6, reserved bits >F8 by >3012 MOVB R0,@>8C02". The same register write from XB's `CALL LOAD(-29694,248,134)` didn't reach the register. An ISR that wrote the F18A unlock (>1C, >B9 twice) then `SBO 0` at R12 >0800 stopped only on the SBO; the VDP check stayed at 0. The 4QI (V2.2) and 99/4 (1979) booted to their menus with the check on and no hits.

Sorting and cell editing (full-screen control): sorting by End, Value and Mask puts empty cells first ascending and last descending. Typing A023 into a word Address gave >A022, A031 into its End >A030; End 9000 on a >A010 row gave >A010; CRU End 0100 from >0006 gave >0024 (16 bits); VDP register Value 1FF gave >FF, and register 99 gave #63, pulling End up to #63. Clicking a cell takes one click to select the row and another on the field itself. Register number fields are at least two digits wide, so one click on "#7" enters it (one digit wide, they were hard to hit).

Not tested in the app: the TIPI and TI disk controller write ports (writing them signals the TIPI or commands the FD1771). The Type pop-up can only be changed with full-screen control, and it needs Finder granted too, since Finder can count as frontmost.

## Step Over

The CPU Explorer's Step Over button (and Emulator > Step Over, ⇧⌘S) is enabled while paused when the next instruction is BL, BLWP or XOP (`TMS9900CPU.isCallAtPC` peeks the opcode at `pc`, no side effects). It runs the call as a Step, then resumes with a `ReturnTracker` (in `TMS9900CPU.swift`) that stops at the return.

- **BLWP/XOP.** Stops after the RTWP run in the callee's workspace that restores the caller's WP. An interrupt's RTWP restores the callee's WP, so interrupts need no tracking. PC isn't compared, so DATA words read through `*R14+` (DSRLNK's `DATA 8`) work.
- **BL.** The word addresses holding the return address are marked, starting with R11 after the BL. Registers are memory, so copies in other registers, other workspaces, a stack or RAM work the same:
  - `TMS9900Instruction.readOperandWordValue` notes a data read from a marked word (not `isFetching`, so MOV/CLR destination reads don't count); `writeOperandWordResult` then marks its destination (MOV R11,R12, MOV R11,*R10, MOV *R10+,R11, INCT R11, AI R11,2).
  - Every other write unmarks: the CPU's `writeWord`, `writeByte` and `writeRegister` (a nested BL's new R11, LI, byte writes).
  - `*Rn+` keeps a marked register marked across its own increment (MOV *R11+,R0 reading DATA).
  - The return is a B through a marked register (`B *R11`, `B *R12`, `B @2(R11)`), or reaching the plain return address with the caller's WP (catches a hard-coded `B @label`).
- **Stopping.** The returning instruction sets `stopRunning` and skips that instruction's interrupt check, so it stops at the return point rather than at an ISR entry; the interrupt is taken on the next resume. The exit block then decodes the next instruction, as for a breakpoint hit.
- **Cancelling.** Any stop (Pause, a breakpoint hit, a reset) clears the tracker in the run loop's exit block. Resume starting a step-over doesn't skip a PC breakpoint at the subroutine's entry.
- **Limits.** A return address saved with two MOVBs or rebuilt by arithmetic from unmarked values isn't followed; a BLWP routine that leaves without an RTWP in its own workspace runs until Pause; an `X` that executes a call doesn't enable Step Over.
