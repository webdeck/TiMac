# Breakpoints

The Breakpoints window (⌘B, `BreakpointsView`, `BreakpointsViewModel`) lists address breakpoints and the "Break on" checks. The model and every check live in `Emulator/Breakpoints.swift`.

## What a hit does

- **When the CPU stops.** A PC breakpoint stops before its instruction runs; the run loop checks `pc` first. Any other hit sets `stopRunning` (`TMS9900CPU.stopAtBreakpoint`), so the instruction that made the access finishes first.
- **What the windows show.** The run loop's exit block decodes the next instruction (PC rewound, as when paused). The CPU Explorer then shows the triggering instruction as the previous one, and the next as current. `AppModel.showBreakpointHit` opens the Breakpoints window, then the CPU Explorer, which ends up key. The window opener is `openWindowAction`, set in the emulator window's `onAppear`.
- **The hit in the Breakpoints window.** It's highlighted: a red arrow and the selection on a breakpoint's row, or a red row for a check. A line under the table describes the access, with the value read or written and the instruction that made it, for example "Wrote >0F to >8379 by >0AAC AB R14,@>8379". Resuming clears all of it (`resume()` calls `Breakpoints.clearLastHit()`), and drops the selection if it is still the hit row.
- **Values.** Values are a byte or word as accessed, a VDP or GROM byte, or a CRU bit. Memory, VRAM, GROM and CRU reads are checked after the read, once the value is known (`MemoryBus.readWordUnchecked`, `TMS9901CRU.readBitUnchecked`). A hit only stops the CPU after the instruction, so the order doesn't change anything.
- **No hits while stepping or paused.** `hit()` requires `cpu.isRunning`, so Step never stops or counts. Resume skips a PC breakpoint at the resume address once (`skipPCBreakpoint`).
- **Hit counts.** They're runtime only. Every emulator reset clears them (`resetInternal`). Editing a breakpoint's type, address or bank clears its count.
- **One stop per instruction.** All hits in one instruction are counted. The first is the one described.

## Hooks (all under the CPU lock, on the CPU thread)

Every hook is `if Breakpoints.shared.isArmed { ... }`, one Bool load when nothing is on.

| Hook | Where |
|---|---|
| PC | the run loop in `TMS9900CPU.resume()` |
| ROM/RAM read | `MemoryBus.readByte`/`readWord`, before the scratchpad remap |
| RAM write | `MemoryBus.writeByte`/`writeWord`, before the scratchpad remap |
| VRAM read/write, VDP register | `MemoryBus.mappedRead`/`mappedWrite` at >8800/>8C00 |
| GROM read/write | `MemoryBus.readGROM`/`writeGROM` data accesses |
| CRU read/write | `TMS9901CRU.readBit`/`writeBit` (raw address) |
| Invalid instruction | `TMS9900Instruction.invalidInstruction()` |
| Unsupported instruction | the RSET, CKON, CKOF and LREX executors in `TMS9900Instruction` |

### Rules for the hooks

- **Data reads only.** A read counts only with an instruction (so debugger peeks and `writeByte`'s read-before-write are excluded), and not while `MemoryBus.isFetching`. That flag covers instruction fetches and `TMS9900Instruction.readUnusedOperand`: the operand reads the TMS9900 makes and throws away (MOV/MOVB/CLR/SETO destinations, B/BL targets). Without it, every `MOVB R0,@>8C00` would read a write-only port.
- **Byte vs. word.** A byte access matches its own address. A word access matches either byte.
- **Bank.** Memory breakpoints take an optional bank:
  - at >6000–>7FFF, the cartridge ROM bank (`Module.currentRomBank`: the board's `romPage`, FinalGROM's `bank`, or the plain module's bank);
  - in SuperAMS RAM, the SAMS page;
  - empty means any bank;
  - outside banked memory the bank is ignored.
  - A hit in banked memory names the bank, for example "Read >12 from >6000 (bank 1)".
- **VRAM address.** It comes from `vdp.address`:
  - a data write goes to it;
  - a data read returns the byte prefetched one behind it.
- **GROM address.** A data read returns the byte prefetched earlier. `MemoryBus.gromCurrentByteAddress` records where it came from. Working it out from the address counter got the 8K page wrong after the address was set to a page's last byte. For example, the console's start-up GROM reads were reported at >1FFF, past the end of the GROM.
- **VDP register writes.** `MemoryBus` keeps its own two-byte latch (`vdpLatchedByte`) so it works for every VDP. The PICO decodes in C. The register number is `& 0x07`, or `& 0x3f` for an unlocked F18A.
- **CRU addresses** are shown and entered as R12 values (bit × 2).

## Checks

- **Write to read-only ROM:**
  - console ROM (<>2000);
  - a plain one-bank cartridge (`Module.isUnbankedROM`).
  - Bank-switched cartridges and boards are skipped: their ROM writes switch banks.
  - DSR ROM at >4000–>5FFF, unless the SAMS mapper is visible: each card's `DSRMemoryPool.isWritable(offset)` says which bytes take writes. The default is none. TIPI: the odd bytes of its >5FF8–>5FFF ports. TI disk controller: the FD1771 write ports (`(offset & >1FF9) == >1FF8`). HFDC: tape, HDC write, clock and its RAM (>5000–>5FFF).
- **Unsupported instruction:** RSET, CKON, CKOF and LREX. They're valid TMS9900 opcodes, but the console has no hardware for them.
- **Write to read-only GROM:** a GROM data write anywhere the module isn't GRAM (`CartridgeBoard.isGRAM`; FinalGROM 99 in GRAM mode).
- **Write to input-only CRU:** only console pins 16–31 in input mode. Writes to bits 1–15 set 9901 interrupt masks, so they're legal.
- **Duplicated CRU bit:**
  - a console address at >20 or above (the 32 bits repeat to >3FF);
  - or a `.mirrored` bit;
  - clock registers (clock mode, bits 1–15) count only for the >20+ repeat.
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
  - **What's tracked.** RAM tracks scratchpad and 32K by CPU address, and SuperAMS by physical offset. Cartridge and DSR RAM aren't tracked.
  - **When they clear.** On every BLWP to vector >0000, which is reset and software's soft reset (QUIT).
  - **Turning a check on mid-run** starts its map as all written, so it fires only after the next reset. Clearing it instead made everything written earlier fire, and a value that's only ever read fired every frame: the ISR reads GPL R14 (>83FC) with `AB R14,@>8379` but never writes it.
  - **Hits at power-up.** The console ROM reads uninitialized RAM (>837C, by `SZCB` at >006A, then registers such as >83CF and >83E1 by >07B2) and VRAM (>0000, at >0802).
  - There's no uninitialized GRAM check: the only GRAM device, FinalGROM 99, loads its GRAM from an image. Raw value 10 was that check; `BreakpointSettings` decodes checks one by one and drops unknown ones.

## Saved settings

`BreakpointSettings` (the breakpoints and the checks) is JSON in the `Breakpoints` default (`SettingsModel.getBreakpoints`/`setBreakpoints`). `BreakpointKind` and `BreakpointCheck` raw values are saved: append new cases, don't reorder.

## Tested

In the app, with Extended BASIC:
- **PC:** stopped and highlighted, opened the CPU Explorer at that PC, survived a relaunch, didn't count while single-stepping, and its count cleared on Reset.
- **RAM write** at >8379: stopped on the boot clear loop, then on the ISR's `AB R14,@>8379`, value shown.
- **VRAM write** at >0000: "Wrote >80 to VRAM >0000 by >7B38 MOVB *R7+,@>8C00".
- **VDP register 7** with `CALL SCREEN(5)`: "Wrote >04 to VDP register 7 by >06B2 MOVB @>83E5,*R15".
- **GROM read** at >6000 on QUIT: "Read >AA from GROM >6000 by >067E MOVB *R13,R11".
- **VRAM read** at >02A4 while XB scrolled: "Read >B2 from VRAM >02A4 by >7B1A MOVB @>8800,*R7+". The CPU stored >B2 ('R') too, and the VDP address was then >02A6.
- **CRU write** at R12 >0024: "Wrote 1 to CRU bit at R12 >0024 by >033C LDCR R1,3". **CRU read** at R12 >0006: "Read 1 from CRU bit at R12 >0006 by >0346 STCR R4,8".
- **Memory read with a bank** at >7000 in XB: `CALL PEEK(28672,A)` hit "Read >D2 from >7000 (bank 0) by >6FA4 MOVB *R3+,*R5+". With the bank set to 1, the same PEEK's bank-0 read was skipped, and only XB's own "Read >0004 from >7000 (bank 1) by >7042 CZC @>7000,R0" stopped.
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

Not tested in the app: the TIPI and TI disk controller write ports (writing them signals the TIPI or commands the FD1771). The Type pop-up can only be changed with full-screen control, and it needs Finder granted too, since Finder can count as frontmost.
