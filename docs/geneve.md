# Geneve 9640

Settings > Emulator > Console: Geneve 9640 (`ConsoleModel.geneve`). Needs `geneve.zip` in the ROMs folder (`docs/roms.md`). It's built in stages; so far the CPU, the board, the clock, the V9938 and the sound chip run, and the boot ROM draws its start screen and waits for a key.

**Not yet:** the keyboard, booting from disk, GPL mode's TI keyboard, mouse, saved states (`EmulatorStateModel.save` refuses), heat map, PFM 512, GenMod and MEMEX.

| File | Holds |
|---|---|
| `Emulator/GeneveBoard.swift` | Mapper, DRAM, SRAM, boot ROM, GROM simulation, cartridge pages, clock, CRU flags and 9901 pins. From MAME `ti/geneve.cpp`, `bus/ti99/internal/genboard.cpp` |
| `Emulator/TMS9995.swift` | What a TMS9995 has that a TMS9900 doesn't. From MAME `tms9995.cpp` and the data manual (`manuals/TMS9995.pdf`) |

## How it fits in

- `TMS9900CPU.shared` runs both chips. `cpu.tms9995` and `MemoryBus.geneve` are nil on a TI. `Console.selectBoard` sets them, inside a system reset or at launch, before the first one.
- `MemoryBus` hands every CPU access to the board when there is one; the TI path is otherwise untouched.
- The V9938 is required (`requiredVDP`). The Cartridges and Tapes menus, E/A programs and the settings a Geneve has no use for are disabled (`notOnGeneve()`).
- `MemoryBus.fit` keeps cards other than the RS232 cards off its bus. The IDE card's TI-mode DSR answers for the boot file and returns no data, and the boot ROM then jumps into empty memory.
- Boot ROM 0.98 (default), 1.00 or 2.00: `GeneveBoard.BootROM`, saved as `GeneveBootROM`.

## Memory

2 MB of physical memory in 256 pages of 8K, `memory` in the board. Eight map registers pick the page of each 8K block: >F110–>F117 in native mode, >8000–>8007 in TI mode. After a reset the boot ROM is in every block until CRU >1EF6 turns the mapper on.

| Pages | |
|---|---|
| >00–>3F | DRAM, 512K (>36, >37 the cartridge, >38–>3F the GROMs in TI mode) |
| >B8–>BF | the Peripheral Expansion Box |
| >E8–>EF | SRAM, 64K (32K and the 32K upgrade) |
| >F0–>FF | the boot ROM, 16K repeated |

The Memory Explorer shows the pages, and MCP `peek` and `poke` take them as `space` `physical` (page × >2000 + offset).

## Timing

The TMS9900's cycle counts and waits don't apply. `TMS9995.now` counts cycles of 333 ns as the chip makes each access, in order, and `finish` puts the instruction's total in `instruction.cycles`.

- A byte costs 1 cycle in SRAM and 2 elsewhere, 3 with CRU >1EFE's extra waits. A word off the chip is two bytes. On the chip a word costs 1.
- The next instruction is fetched before the current one's last write, so code that changes the very next instruction runs the old one. `forgetPrefetch` drops it when a debugger changes memory.
- A video access holds the *next off-chip* access for up to 14 cycles while CRU >0032 is set. Code running on the chip isn't held. MAME holds that too, and its comments say real hardware doesn't.
- Internal cycles are TI's Table 9 less the accesses.

`tests/geneve/timing.a99` times 34 instructions with code, registers and data each on the chip, in SRAM and in DRAM, in TiMac and in MAME. All agree within 1% except:

| | TiMac | MAME |
|---|---|---|
| DIV, DIVS, LDCR, STCR | the data manual's counts | its own, marked unverified |
| MPYS, SLA by R0 | the data manual's | 1–3 cycles less |
| Video write from on-chip registers | not held | held |

`tools/tms9995-check/run.sh` checks the CPU alone: results, traps, interrupts and Table 9, with stubs.

## Interrupts

Reset, NMI (LOAD), MID (undefined opcodes, >0008), INT1 (the 9901, >0004), overflow (level 2, >0008 too), decrementer (>000C) and INT4 (>0010, the box). They're decided at the prefetch. INT1 and INT4 are latched, so a short pulse isn't lost.
