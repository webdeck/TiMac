# GPL Explorer

The GPL Explorer (`⌥⇧⌘E`, `GPLView`, `GPLViewModel`) shows the console ROM's GPL interpreter the way the CPU Explorer shows the CPU. GPL itself is described in `library/manuals/LANGUAGE/GPL/gpl_programmers_guide-OCRed.pdf`.

## The fetch hook

The interpreter fetches every GPL opcode at CPU **>0078** (`MOVB *R13,R9`), right after its `LIMI 2`/`LIMI 0` interrupt window at >0070. This is the same address in the 99/4A and 99/4 ROMs (the QI uses the 4A ROM). `GPL.fetchPC` in `TMS9900CPU.swift` holds it.

- The GROM prefetches: at >0078 the next data read returns the byte prefetched from `MemoryBus.gromCurrentByteAddress` (`gromAddress` is already one past it). That address is the GPL PC (`MemoryBus.gromReadAddress`).
- **Geneve.** In GPL mode MDOS's console ROM has the same fetch at >0078, and `gromReadAddress` comes from the board's GROM counter. Outside GPL mode (`MemoryBus.runsGPL`) an instruction at >0078 is any program's, and nothing is recorded.
- `executeCurrentInstruction` records it in `TMS9900CPU.gplPC` (and the one before in `previousGPLPC`) each time it runs >0078: one compare per instruction. A reset clears both.
- `gplInstructionAddress`: paused at >0078, the instruction about to be fetched; anywhere else, the one in progress. The window's **At Fetch** light shows which. Paused elsewhere, the CPU is inside a GPL instruction, an interrupt, or a program outside the interpreter (an E/A program, a ROM cartridge).

## What the window reads

All under the CPU lock, without side effects:

| Section | Source |
|---|---|
| GPL PC, previous and current instruction | `gplInstructionAddress`; the previous is `gplPC` at a fetch, else `previousGPLPC`. `GPLDisassembler`, one line each, from `gromMemory`; names and the label at the right from a listing of the console's or cartridge's GROMs (**Symbols** in `docs/object-files.md`), and the current instruction's source line under it (**Source lines** there) |
| STATUS | >837C. Bits 7–3: H, GT, COND, CARRY, OVF |
| Status Block | >8370–>837F (GPL Programmer's Guide table 3.5): MAXMEM, DATSTK, SUBSTK, KEYBRD, KEY, JOYY, JOYX, RANDOM, TIMER, MOTION, VDPSTT, STATUS, CB, YPT, XPT |
| Subroutine stack | Three lines reserved (`lineLimit(3, reservesSpace: true)`), so the window doesn't resize as the stacks grow and shrink. Words from >8300+SUBSTK down to >8380 (empty at SUBSTK >7E), top first. CALL, MOVE and SCAN push the return GROM address |
| Data stack | Bytes from >8300+DATSTK down to >83A0 (empty at DATSTK >9F), top first. Software can move either stack; the window assumes the console's bases and shows at most 16 entries |
| Workspace | >83E0, R0–R15. Fixed roles from the ROM (tooltips): R9 opcode, R13 GROM read port (>9800), R14 system flags (>0100 at reset), R15 VDP write address port (>8C02); R4, R5, R8 dispatch scratch, R6 the GROM address written, R11 BL return, R12 CRU base |
| FAC, ARG | 8 bytes at >834A and >835C, then the radix-100 number they hold (`TISectorDecoder.radix100`, the Disk Explorer's decoder), or "not a number" |

## Stepping

`TMS9900CPU.stepGPL()` and `stepOverGPL()` set a `GPLStep` and resume. The run loop checks it before each instruction, before the PC breakpoints, and stops *before* >0078 runs. The exit block re-decodes so every explorer shows the stop point, and clears the step on any stop (Pause, breakpoint, reset).

- **Step:** stops the next time the CPU reaches >0078 after leaving it. Outside the interpreter that may never happen; Pause stops it.
- **Step Over:** enabled when the GPL instruction about to run (or in progress) is CALL (>06). Stops at the fetch of the CALL's address + 3 with SUBSTK back to its value at the CALL, so a recursive call to the same routine doesn't stop early. On any other instruction it is a Step.

## Editing (paused)

- **GPL PC:** only at a fetch. `setGPLPCIfPaused` calls `MemoryBus.setGromReadAddress`, which sets the address and prefetches as the CPU's two address writes do.
- **STATUS, DATSTK, SUBSTK:** `setGPLBytesIfPaused`, through `MemoryBus.editCPUByte` (as the Memory Explorer and MCP `poke`).
- **FAC, ARG:** a decimal number (`-1.5E10`, `.25`) typed in the number field, a `CommitTextField`. `TISectorDecoder.radix100Bytes` encodes it from its decimal digits, not a Double, rounding to the 7 mantissa bytes as TI does (14 digits, 13 when the leading radix-100 digit is under 10); range about 1E-128 to 9.99E127. Text that isn't a number, or is out of range, changes nothing. While running the number is plain text over a hidden field of the same size, so the rows don't shift.

## Elsewhere

- **Breakpoints:** kind `gplPC` ("GPL PC at", raw value 13). `Breakpoints.checkPC` tests it when the PC is >0078, against `gromReadAddress`; no value or bank. See `docs/breakpoints.md`.
- **MCP:** `state` has a `GPL PC … at fetch … STATUS … DATSTK … SUBSTK …` line; `open_window`/`close_window` take `gplExplorer`.
- **Test:** `tests/gpl-explorer/`.
