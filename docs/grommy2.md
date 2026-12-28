# Grommy2 and TePhOS 9t9

The grommy2 (Erik Piehl) replaces the console's three system GROMs with one board: an STM32G070 that answers GROM >0000–>5FFF from flash or RAM. TePhOS 9t9 (OPA Phoenix Technologies) is a 96K GPL operating system that its installer flashes into the grommy2's four banks. `Grommy2.swift` models the board's documented behavior in Swift (high-level emulation); it doesn't run the firmware. Running the real firmware is a follow-up.

Sources: the grommy2 README (0.7.21, github.com/Speccery/StrangeCart-Doc `grommy2/`), the "grommy 2 boards" presentation and QuickGuide PDFs (in git-ignored `library/manuals/HARDWARE/GRAM/Grommy2/`), and the config utility's source `config.gpl` (github.com/Speccery/1bpp2basic, GPL-3.0, read as protocol documentation only). The firmware images (`grommy2-0.7.91.bin`, `grommy2-1.0.20.bin`) were read only for their build dates.

## Settings (Settings > Emulator, Grommy2 group)

- **Grommy2** menu: Off, On (Firmware 0.7.91), On (Firmware 1.0.20), stored as `Grommy2Enabled` and `Grommy2Version`. Turning it on or off asks first and resets the console; the board powers up inside the reset. Works with any console model.
- Switching firmware while it's on doesn't reset: only the version query's reply changes. The TePhOS installer expects 0.7.91 (`V00.07.5B Y1808.0F`).
- **A12/A13 wires** (`Grommy2AddressWires`): the two wires from the CPU address lines that TePhOS asks for. Without them the board sees GROM base 0 in mode 0. Applies at once.
- **/BANK1** and **/FAILSAFE** (`Grommy2Bank1Switch`, `Grommy2FailsafeSwitch`): read at power-up only.
- **Power Cycle Grommy2** resets the console and powers the board up. **Restore Stock GROMs to Bank 0** asks first, then resets the console and copies its GROMs into bank 0 and the failsafe GROM inside the reset (the running program may be reading bank 0), and saves the flash.
- A status line: mode, bank, the page in each 8K frame, shadow mode.

## Behavior

- **Storage.** Flash is 13 pages of 8K: banks 0–3 are pages 0–11 (bank n = 3n…3n+2), page 12 is the failsafe GROM. GRAM (bank 8) is pages 128–130.
- **Banking modes**, one view of three 8K frames for >0000, >2000, >4000:
  - 0, TI standard: bank = GROM base & 3 (`(port >> 2) & 3`, the A12/A13 lines), base 0 without the wires.
  - 1, grommy2 (power-up default): the bank chosen by command 01 (0–3, or 8 for GRAM). Bank 0 at power-up, bank 1 with /BANK1.
  - 2, 8K paging: the pages set by command 0B.
  - 3, failsafe (/FAILSAFE at power-up): the failsafe GROM in frame 0, GRAM pages 129–130 in the others. *Guess:* the presentation says "6K GROM + 18K GRAM"; the frame-0 split isn't documented.
- **Writes.** With shadow on, a GROM write goes to GRAM at the same address whatever is read. Otherwise only frames showing a RAM page take writes. Flash changes only through commands.
- **Command port.** 16 data writes in a row to >5FF0…>5FFF: command, its complement, p2–p7, `EPGROMMY`. A GROM data read or a write elsewhere breaks it off; the prefetch when the address is set doesn't. A bad complement or unlock string is ignored. Then >5FF0–>5FFF read the reply until the next command: `OK`, return code (1/0), mode << 4 | bank, shadow, the three pages, version major, minor, build, yy, mm, dd, 0, 0. The reply layout is from `config.gpl`'s reads.
  - 00 version, 01 select bank, 02 copy bank 0–3 to GRAM, 03 shadow on/off, 04 program bank 0–3 from GRAM (p3: mask of 4K blocks, >3F all), 05 compare (return code), 08 burn the failsafe GROM from GRAM's first 8K, 09 set mode, 0B set pages (p2–p4), 0C burn p4 2K pages from GRAM page p2 to flash page p3.
  - 06 (update firmware) and 07 (run ARM code) need the firmware: they reply with return code 0. 08 and 0C are "undocumented" in `config.gpl`; their parameters are as it sends them.
- **Reset.** The board can't see the console reset, so Emulator > Reset keeps mode, bank and GRAM. Power-up state comes at launch, when it's fitted, and from Power Cycle.

## Files and state

- Flash: `~/Library/Application Support/Grommy2/flash.bin` (in the sandbox container), 104K, written atomically after each command that changes flash and after an explorer edit. When it's missing, bank 0 and the failsafe GROM are seeded in memory from the console's GROMs (`GromMemoryPool.consoleGROMBytes`) and banks 1–3 are erased; nothing is written until a command changes flash, so a missing BIOS never lands in the file. An unsaved seed follows a new BIOS or console (`consoleGROMsChanged`).
- `flash.bin` holds TI's GROMs, and TePhOS once flashed: never commit or share it. It isn't part of Help > Report a Bug.
- Saved states: `MemoryBus.SavedState.grommy2` holds mode, bank, pages, shadow, GROM base, a command in progress, the reply and GRAM (so a bug report's `.tistate` carries GRAM, as it carries RAM). Flash stays in its file. The settings come back with the rest of the defaults.

## Debugging

- GROM Explorer: with the board fitted, a picker shows >0000–>5FFF as the console reads it (**Active**), or one bank, GRAM or the failsafe GROM (read-only), plus the status line. Edits in the Active view change the byte the console reads, flash included.
- MCP `grommy2` tool (`docs/mcp.md`): `state`, the command log (`record`/`stop`/`clear`/`log`), `power_cycle`.

## TePhOS 9t9

- Install from the release zip (v1.81.2506.02, tephos.com). Copy `FinalGrom99/TEPHOS9T9-8.bin` and `TEPHOS9T9-G.bin` into the FinalGROM99 folder. Their 8.3 names (`TEPHOS~1`, `TEPHOS~2`) lose the `G`, so the board takes the image type from the Mac's name (`docs/finalgrom99.md`); without that, the `-G` file loaded as ROM and hung, and 8.3 names such as `TEPHOS-G.BIN` were needed.
- `TEPHOS-G` is the grommy2 config utility (GROM, with firmware 0.7.91 at >8000); `TEPHOS-8` is the installer. The installer shows `HOME COMPUTER >0B5BC3`, `V1.81.2506.02 >0AAE9E` and `Grommy2: V00.07.5B Y1808.0F`, then after `YES` programs banks 0–3 (shadow on, write 24K, command 04 with >3F, for each bank) and sets mode 0.
- Turn on the A12/A13 wires: the Micro-Manager finds 9T9 BASIC, EDITASSEMBLER and WRITER across GROM bases only with them.
- The Micro-Manager's arrow keys repeat with no delay, about one row per 50 ms held, so an ordinary 100 ms press moves two rows. MAME 0.289 (TePhOS in a GRAM Kracker, held FCTN-X for 3/6/9 frames → 1/2/3 rows) does the same: TePhOS behavior, not TiMac's.
- GROMMY2 CONFIG first draws `VER 0.0.00 … PG 01 02 03` from a template, then writes the real values a digit at a time, so a screen read right after it starts can show `VER 0.0.00` or `0.7.00`. Wait for `VER 0.7.91`.
- Licensing: TePhOS may run in emulators but may not be bundled with one (`docs/licensing.md`). Nothing of it is in the repository.
