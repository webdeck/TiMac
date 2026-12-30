# Geneve 9640

Settings > Emulator > Console: Geneve 9640 (`ConsoleModel.geneve`). Needs `geneve.zip` in the ROMs folder (`docs/roms.md`). MDOS boots from floppies, hard disks and the PFM 512, its GPL mode runs TI software, and the PEB cards under **Cards** work. **Geneve 9640 GenMod** (`.genmod`, `genmod.zip`) is the same board with more memory.

| File | Holds |
|---|---|
| `Emulator/GeneveBoard.swift` | Mapper, DRAM, SRAM, boot ROM, GROM simulation, cartridge pages, clock, CRU flags and 9901 pins. From MAME `ti/geneve.cpp`, `bus/ti99/internal/genboard.cpp` |
| `Emulator/PFM512.swift` | The flash memory in place of the boot ROM. From MAME `at29x.cpp` |
| `Emulator/GeneveKeyboard.swift` | The 101-key keyboard and the board's shift register. From MAME `genkbd.cpp`, `genboard.cpp` |
| `Emulator/TMS9995.swift` | What a TMS9995 has that a TMS9900 doesn't. From MAME `tms9995.cpp` and the data manual (`library/manuals/HARDWARE/CPU/TMS9995.pdf`) |

## How it fits in

- `TMS9900CPU.shared` runs both chips. `cpu.tms9995` and `MemoryBus.geneve` are nil on a TI. `Console.selectBoard` sets them, inside a system reset or at launch, before the first one.
- `MemoryBus` hands every CPU access to the board when there is one; the TI path is otherwise untouched.
- **State a window reads is in fixed storage** (`fixedStorage`), never a Swift array: MDOS rewrites the mapper all the time, and the Heat Map copying the page array as the CPU thread replaced it crashed the app.
- The V9938 is required (`requiredVDP`). The Cartridges and Tapes menus, E/A programs and the settings a Geneve has no use for are disabled (`notOnGeneve()`).
- `MemoryBus.fit` keeps cards other than the RS232 cards, the Horizon, the IDE card and the SCSI card off its bus.
- Boot ROM 0.98 (default), 1.00 or 2.00, or a PFM 512 or 512A: `GeneveBoard.BootROM`, saved as `GeneveBootROM`.
- **Crash on an Intel Mac at the Geneve's start (2.0b1, b2 and b5; [issue 3](https://github.com/webdeck/TiMac/issues/3)).** The boot screen is Graphic 7, whose `pico9918_v9938_direct_lut` fills `pico9918_palette_lut` with `movdqa`, which needs a 16-byte aligned address. The core (v2.0.0-alpha3) aligns the table to 4 and declares it in `pico9918_priv.h` without that, so clang assumes 16. Where the linker put it decided: a multiple of 16 in b3 and b4, 8 more in the others. `Package.swift` defines `__aligned(n)` as at least 16; it can go once the core's header says `__aligned(4)`.
  - Rosetta doesn't fault on it, so check the address in a build: `nm -arch x86_64 <TiMac> | grep palette_lut` must end in 0.
  - `open -a TiMac --args -ConsoleModel ti99_4a` starts as a TI-99/4A for one launch, if TiMac isn't already running.

## Memory

2 MB of physical memory in 256 pages of 8K, `memory` in the board. Eight map registers pick the page of each 8K block: >F110–>F117 in native mode, >8000–>8007 in TI mode. After a reset the boot ROM is in every block until CRU >1EF6 turns the mapper on.

| Pages | |
|---|---|
| >00–>3F | DRAM, 512K (>36, >37 the cartridge, >38–>3F the GROMs in TI mode) |
| >B8–>BF | the Peripheral Expansion Box |
| >E8–>EF | SRAM, 64K (32K and the 32K upgrade) |
| >F0–>FF | the boot ROM, 16K repeated, or a 128K bank of the PFM |

**Writes to the chip's own memory trash the page behind it** (>F000->F0FB, >FFFA->FFFF; `writeBehindChip`). The TMS9995 puts them on the bus as a write of one byte with "non-specific data" (data manual, 2.3.1.2), and J. P. Hoddie's *9640 Programming Notes* warn of it. A word write hits only its even byte. TiMac writes the first byte inverted, so the damage shows. MAME leaves the page alone. Only RAM pages: whether it reaches the PFM or the box isn't known.

The Memory Explorer shows the pages, and MCP `peek` and `poke` take them as `space` `physical` (page × >2000 + offset).

## PFM 512

A 512K Atmel AT29C040 (PFM 512, 512-byte sectors) or AT29C040A (PFM 512A, 256-byte sectors) in the boot ROM's socket.

- P4 (CRU >0028) and P13 (>003A) pick the bank in pages >F0–>FF, 1 and 2 of its number; P5 (>002A) at 1 turns the output off. Bank 0 is the core and most of MDOS, 1–3 the flash disk. After a reset it's bank 0.
- The chip's commands (AA to >5555, 55 to >2AAA, a code) are MAME's: unlock and program a sector, protection on and off, ID, erase, boot block lockout. A sector takes 7 ms, and reads meanwhile toggle a bit. The timers run in the board's emulated time.
- Its pages have no `Page.memory` pointer, so a read reaches `PFM512.read`, which has side effects. `physicalByte` and the debuggers use `peek`, and an edit is kept in the file.
- **New.** It holds boot ROM 2.00 in every page of bank 0, write-protected, so it boots as that ROM and MDOS's own tools can program it. A real one came with its core. **Erase PFM…** does the same.
- **Checked against MAME** (PFM 512 and 512A): after `PFMCOREUP` and `PFMSYS` with the same files, all 512K are identical, and on the 512A after `PFM512F` too. A cold start takes as long: the BIOS screen ends at 7.8 s (MAME 7.75 to 8.0) and the prompt comes at 11.1 s (MAME 11.0 to 11.25). A warm reset is quicker. `PFM512F` writes leftover memory (its last command, MDOS's free page list) into the flash disk's first sector, so compare its first run after a cold start.
- **File.** `Application Support/Geneve/pfm512.nvram` and `pfm512a.nvram`, in MAME's layout: version, flags (1 protected, 2 and 4 the locked boot blocks), then the flash. Saved 5 s after a sector is written, on changing the boot ROM or console and on quit. A saved state doesn't hold it, as with the Grommy2's flash.
- MDOS boots from it in about 6 s. Its menu's name table is at VRAM >10000.
- `ASSIGN` wants the colon: `ASSIGN F=DSK6:`. `F=DSK6` doubles the device name, and `DIR F:` says "Device error".
- **Drive letters stop at `J`** until `LASTDRIVE = P` (the highest it takes) raises the limit: `ASSIGN K=TIP1:` before it says "Syntax error in command". It works only in `AUTOEXEC`, on the drive MDOS boots from, and needs the spaces around `=`. From the 7.46 source (`MAXDRV`, `CLI/BATCMDS`); works on 7.46 booted from the TIPI.

## GenMod and MEMEX

`ConsoleModel.genmod`: a daughterboard on the gate array brings out the upper two page bits, so a MEMEX card fills the physical space, and a box holds two switches. From MAME `genboard.cpp` (`genmod_decoder_device`), `memex.cpp` and `library/manuals/HARDWARE/GENEVE/Geneve/GENMOD.pdf`. `GeneveBoard.applySettings` fits it (`hasGenMod`); it has boot ROMs of its own, 1.00 and 2.00, and PFM files of its own.

| Pages | |
|---|---|
| >00–>3F | the board's DRAM with TI mode on, else the MEMEX |
| >40–>EF | the MEMEX |
| >BA | the box's >4000–>5FFF, for card DSRs. The MEMEX isn't there, nor in its mirrors >3A (DRAM in TI mode) and >7A |
| >F0–>FF | the boot ROM or PFM |

- Speech (page >BC), FORTi and the Horizon's RAMBO answer before the MEMEX, which still takes their writes.
- **Turbo** (`GenModTurbo`, default on) makes every MEMEX byte 1 cycle, >1EFE's extra waits included. The board's memories, page >BA and the gate array's devices keep theirs. A video or sound access has the waits of the page mapped at its address, as in MAME.
- **TI mode** (`GenModTIMode`, default on, as the manual says for an unplugged switch box; MAME's is off). The gate array reads its GROMs from the DRAM, so with it off GROM accesses reach the MEMEX at the CPU's address, and MDOS says "not configured for GPL". Changing it resets.
- The MEMEX's switch 2 is on, as the GenMod manual asks: only >BA's mirrors are blocked. MAME's default also blocks >82, >8A… >B2, 7 pages.
- The DRAM and the MEMEX's first 512K are one array here, so what one held shows in the other after the TI mode switch.
- Checked against MAME: `MEM` has the same fast memory and 7 pages more; `timing.a99` agrees as it does on the stock Geneve.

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

## Keyboard

- The keyboard is polled 120 times a second and sends one XT scan code a poll, a bit every 100 µs. The code is at >F118 (>8008 in TI mode), with INT8 on the 9901 while one waits. CRU >1EF2 = 0 clears it, CRU >1EF0 = 0 for 25 ms resets the keyboard, which answers >AA.
- **Threads.** Key events come from the main thread under a lock (`setKey`); everything else runs in emulated time on the CPU's.
- **After a reset, keys still down are sent again**, since ROM 1.00 looks for a held space bar. A pasted key isn't: the boot ROM resets the keyboard on a retry, so one space retried forever.
- **Typing** (`TextPaster`) goes on to the next key once the software has taken all of a key's codes (`whenAccepted`), not on a KSCAN pass. After a reset, keys wait up to 20 s for a steady scan (`genevePowerUpWait`), as the boot ROM drops earlier ones; a `{HOLD}` goes down at once.
- **Caps Lock** is the keyboard's own toggle, so it's tapped when it differs from the Mac's (or its opposite: the ALPHA LOCK setting applies here too). A keyboard reset forgets it, since the boot ROM's reset loses a tap made at launch: typed text then came out in the wrong case, and MDOS takes `DSK2.` but not `dsk2.`. Num Lock starts off.
- **HFDC and the boot ROM.** ROM 0.98 writes >AA55 over the HFDC DSR's code at >5000 after a failed boot, and the DSR copies it again only when its marks are gone. The box's reset clears them (`forgetDSRCode`), or a retry runs garbage.
- **Mac keys** go through the same pacing as a TI's (`applyKeyEvent`), so a tap too short for the software to see is stretched.
- The boot screens are bitmaps, so `read_screen` shows only dots; use `screenshot`.

## MDOS

- ROMs 0.98 and 1.00 boot MDOS up to 6.70 from `SYSTEM/SYS`, with `LOAD/SYS` on the disk for the HFDC. ROM 2.00 boots 7.30 and later from `SYSTEM-SYS` (a dash), with `LOAD-MFM` for the HFDC; those files come with MDOS 7.46. With the wrong files they say "CAN NOT READ FROM FLOPPY DISK". The prompt comes after about 42 s, as in MAME.
- Tested on the HFDC: 6.50 (360K; ROMs 0.98 and 1.00), 6.70 (720K; 0.98) and 7.46 (360K; 2.00). On the CorComp, CorComp Rev A and Myarc DDCC-1: 7.46 (2.00); on the TI controller too, from a single-density disk (DSSD), without `LOAD-MFM`. `library/disks/COLLECT/mess_disks/mdos650.dsk` boots in neither MAME nor TiMac.
- Text comes from MDOS in 40 and 80 columns, so `read_screen` works. `VER` clears the screen first.
- MDOS's `COPY` within one drive asks for a key twice, which eats the next two pasted keys.

## Cards

`GeneveBoard.readBox`/`writeBox` give the cards pages >B8–>BF as >0000–>FFFF: the DSR space, RAMBO at >6000, FORTi at >8400, the SID Master at >5800 and speech. `MemoryBus.fit` keeps the others (TI memory cards, P-Code, CF7+, nanoPEB, Thermal Printer) off the bus, and `SettingsModel.cruConflict` ignores them. Cards get single bytes (`setByte`), never the TI's read-before-write or word writes.

Tested with MDOS 7.46 and boot ROM 2.00; `GENCFG -disp` lists all of these by name:

- **HFDC hard disk:** `geneve.chd` boots 6.50 by itself with ROM 0.98 and 1.00. ROM 2.00 needs `LOAD-MFM` on a floppy or the hard disk, and `SYSTEM-SYS`. `DIR E:\TEST` lists nothing in a directory unless it ends in `\`, in MAME too.
- **Horizon** (CRU >1400, no RAMBO, 32K or Phoenix): `GENCFG` formats it as a RAM disk (`REMAP 6N`, `ASSIGN F=DSK6:`) and a RAM hard disk (`SCSMAP 38`, `ASSIGN G=SCS3:`), and MDOS boots from it with no disk. Leave Split at None: GENCFG's notes say the Phoenix modes don't work with current MDOS (`docs/memory-cards.md`).
- **IDE** (CRU >1900): `SCSMAP 1A`, `ASSIGN G=SCS1:`. The card's TI/Geneve switch (byte order) follows the console. The SRAM has to hold the TI DSR, loaded on a TI. Files MDOS writes have the "modified" flag, which that DSR refuses on the TI (I/O ERROR 02). Boot ROM 2.00 boots from it with `LOAD-IDE` and `SYSTEM-SYS` on volume IDE1, and the card at >1900, which MDOS requires. The `LOAD-IDE` in the MDOS 7.46 distribution (v2.7i) has the wrong load address in its header, >2000 where `LOAD-MFM` and `LOAD-TIP` have >A000. It maps another page at >2000 first thing, so it loses its own code and the ROM loops in its device search, in MAME too. Use v3.05 from github.com/BeeryMiller/LOAD-SYS (branch `IDE`) instead: its header is right, and it boots 7.46 in MAME with the card at >1200, >1500 or >1900. Or change byte 132 of the TIFILES file (byte 4 of the program) from >20 to >A0, which boots at >1900 but not at >1200. The distribution's `LOAD-SCS` has the same wrong header; see SCSI.
- **SCSI** (`docs/scsi.md`): `ASSIGN G=SCS1:`. MDOS finds the card itself, at >1000 to >1D00, by its `SCS1` device name (`SCSI/POWERS`), and drives it without the DSR. `PDMA` starts off with DSR 1.5 and on with 1.6b; `PDMA ON` works with both, as it doesn't need SW2-1. The GenMod gets byte transfers. The card's TI/Geneve switch (CRU bit 7, and which byte of a word ends a transfer) follows the console.
  - **Booting:** boot ROM 2.00, the card at >1200, and `LOAD-SCS` and `SYSTEM-SYS` in the root of SCS1. In the 7.46 distribution's `LOAD-SCS` (v2.7), change byte 132 of the TIFILES file from >20 to >A0. It has >1200 built in (`LI R12,>1200`); elsewhere it stops at "No FDR table found". v3.05 (branch `SCSI`) has the right header, not tried. Boots the Geneve and the GenMod, with DSR 1.5 and 1.6b.
  - Keep the card above the HFDC (>1100). At >1000 it answers `LOAD-MFM`'s sector calls first, which then reads the SCSI disk: "CANNOT LOCATE SYSTEM-SYS FILE ON HFDC".
  - MAME can't check this: its `whtscsi` hangs in its own ROM's power-up on the Geneve.
- **TIPI** (CRU >1800, which MDOS requires): `ASSIGN I=TIP1:`, and MDOS boots from it, with boot ROM 2.00 and `SYSTEM-SYS` and `LOAD-TIP` in `tipi_disk` (`LOAD-TIP`'s TIFILES header names it `LOAD-SYS`; the TIPI goes by the file's name, so that doesn't matter there). The GenMod too, TI mode on or off; its boot ROM 1.00 says "CAN NOT READ FROM FLOPPY DISK". The TIPI mouse works in GPL mode, with `tools/tipi-xb/MOUSE.a99` changed to put page >BA in the mapper at >8002 while it calls the card's code at >4000, then the old page back.
- **RS232/PIO, SID Master 99, FORTi, speech:** from Extended BASIC in GPL mode. MDOS's `COPY` takes the `/2` of `RS232/2` for a switch, so it always writes to the first port. GPL maps DRAM at >4000: a program reaches the SID by mapping page >BA, and FORTi through >BC, elsewhere.

## GPL mode

MDOS's `GPL` program maps the TI's memory, loads a console ROM and GROMs of its own and a module dumped as 8K files, and runs it at the Geneve's speed. `tests/geneve/make-gpl-disk.sh` makes a disk with MDOS 7.46, GPL and modules. `&TI1` runs the title screen version, `&TI2` the 80-column menu, whose labels are cut off in MAME too.

- Pages >38–>3F are the GROMs while map register 6 is >03 (`hasGROMs`); >36 and >37 are the cartridge, write-protected by CRU >1EF8 and >1EFA (F1 and F2 on GPL's screen).
- **KSCAN.** GPL's console ROM has its own, but enters it at >02B2 as the TI's does. `TMS9995.prefetch` reports that fetch (`willScanKeyboard`). It counts as a scan pass, and a pasted key is held for a whole KSCAN and up for another, as on a TI. `runsTISoftware` tells this from GPL's title screen, which takes scan codes.
- **Joysticks** are on 9901 pins INT3–INT7, chosen by P2 (1 = joystick 1). The joystick keys also type their characters, unless software read that stick in the last 500 ms: with KSCAN of its half of the keyboard (>8374 = 1 or 2) in GPL mode, on the pins in native mode. The TI's QUIT check reads joystick 2's pins at every interrupt, so the pins can't tell in GPL mode.
- The joystick port takes the joysticks or the Mechatronics mouse, but not the MBX (`JoystickPortDevice.fitsConsole`; the choice saved for a TI is kept). MAME's Geneve offers only joysticks.
- **Mechatronics mouse,** for TI software in GPL mode. P2 alone selects a stick, so the port never sees "neither", which is what starts a new reading on a TI. TI drivers still write the TI's column number to P2–P4 (6, 7, then 0), so `GeneveBoard.writePin` goes by all three lines. That's a guess at how the adapter copes, not taken from documentation. TI-Artist 2.01 itself falls back to the title screen when started from Extended BASIC 2.4, in MAME too; its driver's read sequence works (`tests/mechatronics-mouse/`).
- **GROM addresses.** Setting the gate array's counter steps it, so it's one ahead and GPL loads each GROM one byte up in its 8K page. The debugger shows the TI's addresses (`gromReadAddress`, `physicalGROMOffset`): the GROM and GPL Explorers, `peek`, GROM and GPL breakpoints, the heat map. The BASIC Explorer works as on a TI.
- Tested: Parsec, Extended BASIC 2.4 with `CALL JOYST`, `CALL KEY` and `CALL SAY`, TI BASIC.

## Mouse

Settings > Joysticks > **Geneve Mouse** (`GeneveMouse.defaultsKey`). It doesn't replace the joysticks. `MouseCapture` feeds it (`docs/input.md`).

- The bus mouse is on the V9938's color bus, so the chip counts its motion: with R#8's mouse bit on (and the light pen's off), S#3 is the X count and S#5 the Y count, -127 to 127, zeroed by reading them. S#1 bit 6 is the right button and bit 7 the middle one. Without mouse mode, motion is lost, as in MAME.
- The left button isn't on the V9938 but on the 9901's INT10, active low.
- pico9918-core has no mouse, so `PICO9918VDP.mappedRead` puts the counts over what the core returns. The VDP Explorer shows the core's values, not the mouse's.
- Half a count per point, MAME's 50% sensitivity.

## Debuggers

- CPU and CRU Explorers: `TMS9995Display` is the decrementer, INT1 and INT4 (asserted, latched), the decrementer's interrupt and the MID flag. The CPU Explorer's window is taller on a Geneve (`hasTMS9995`).
- CRU Explorer: the 9901's pins by the Geneve's names, and the TMS9995's flags as a device at >1EE0. They're live, and flags 2-4 can't be written.
- MDOS Explorer: MDOS's tasks, memory pages, system calls and open files (`docs/mdos-explorer.md`).
- Heat map: `MemoryBus.recordHeat` asks `GeneveBoard.place` where an address lands (`docs/heatmap.md`). Breakpoint checks: `docs/breakpoints.md`.

## Saved states

`EmulatorSnapshot.geneve` (`GeneveBoard.SavedState`) holds pages >00->EF, the gate array, the clock chip, the keyboard with the scan codes on their way, and the TMS9995 (on-chip RAM, flags, decrementer, latched interrupts, the prefetched word). Stepping 1000 instructions after a save and after a load ends in the same registers.

- The boot ROM's or the PFM's pages come from its file, by the `GeneveBootROM` setting saved with the state.
- The chip's clock counts from the app's start, so its times are saved relative to it. `TMS9900CPU.restore` decodes the next instruction again, and takes the time of that fetch back.
- Keys held at the save are released after the load.

## Interrupts

Reset, NMI (LOAD), MID (undefined opcodes, >0008), INT1 (the 9901, >0004), overflow (level 2, >0008 too), decrementer (>000C) and INT4 (>0010, the box). They're decided at the prefetch. INT1 and INT4 are latched, so a short pulse isn't lost.
