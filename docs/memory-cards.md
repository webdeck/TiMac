# Memory cards with RAM disks

Four PEB memory cards, besides the TI 32K and the SuperAMS (`SAMSMemory.swift`):

| Card | File | Port of |
|---|---|---|
| Myarc MEXP-1, 128K or 512K | `TiMac/Emulator/MyarcMemory.swift` | MAME `myarcmem.cpp` (LGPL-2.1+, Michael Zapf) |
| Horizon RAMdisk 4000B | `TiMac/Emulator/HorizonRAMDisk.swift` | MAME `horizon.cpp` (LGPL-2.1+, Michael Zapf) |
| CorComp Memory Plus, 256K or 512K | `TiMac/Emulator/CorCompMemory.swift` | Nothing: inferred from its DSR and board (below) |
| Foundation 128K | `TiMac/Emulator/FoundationMemory.swift` | Nothing: from its manual and DSR (below) |

All are `DSRMemoryPool`s fitted by `MemoryBus.fitMemoryCards()`. That runs at start-up, after `moveTIPI` and `selectDiskController`, and after any change in Settings > Memory or MCP `ramdisk set`; every change resets the console. `fit` refuses a CRU slot already held by an enabled card or the TIPI, and logs a warning. `SettingsModel.cruConflict` checks the TIPI, the disk controller (>1100), the SuperAMS (>1E00), the Myarc, the CorComp, the Foundation (>1E00) and the Horizon before saving, and says which one to move.

## RAM above the console

`MainMemoryPool.cardRAM` (`ExpansionRAM`) is the card answering >2000–3FFF and >A000–FFFF: the Myarc, the CorComp, the Foundation, or the Horizon's on-card 32K. It is checked after the SuperAMS. The 32K write guard is skipped while one is set.

`PagedCardRAM` (SAMS, Myarc, CorComp, Foundation, Horizon) gives the Memory Explorer its "<name> Page" views: `cardRAMStatus` (name, mode, page size, page count, blocks and their pages) and `physicalByte`/`setPhysicalByte`. `MemoryBus.pagedCards` lists the enabled ones.

## Myarc MEXP-1

- Chosen in the Memory Expansion picker (Myarc 128K, Myarc 512K), exclusive with None/32k/SuperAMS. Settings `MyarcMemSize` (128 or 512; unset = off) and `MyarcMemCRUBase` (`MyarcMemory.cruChoices`: >1000, the original card, or >1900, the revised card's jumper; default >1000; choosing the card when its saved base is taken, by a TIPI at >1000 for example, fits it at the other one if that's free: `SettingsModel.freeMyarcCRU`, used by Settings and by MCP `ramdisk set` without `myarc_cru`), `MyarcMemKeepRAM` (keep the RAM in a file).
- CRU: bit 0 = DSR ROM at >4000; bits 1–4 = bank (32K banks; 4 bits at 512K, 2 at 128K, so bank 5 = bank 1). MAME answers at both >1000 and >1900; TiMac answers only the chosen one.
- RAM: bank × 32K + section, sections as MAME `get_base`: >2000 → +0, >A000 → +>2000, >C000 → +>4000, >E000 → +>6000.
- DSR: `myarc512k_xb2_dsr.bin` from `ti99_myarcmem.zip` (8K). Without it the Myarc choices are disabled.
- **ROM patch for the CRU base.** The DSR switches RAM banks relative to R12 (`LDCR @>408F,R5`), so that works at either base. Three words hardcode >1000 (found with xdt99 `xda99`). `MyarcMemory.loadDSR` sets each to the chosen base, only when it reads >1000 (another dump is left alone, with a warning):
  - ROM >00C2 (>40C2): power-up `CI R12,>1000`; only then does it copy the "128K BYTE O.S." menu stub to >6000.
  - ROM >1CE6 (>5CE6): that stub's `LI R12,>1000`.
  - ROM >12DC (>52DC): the RAM-disk directory listing's exit `LI R12,>1000`.
  - SP/PIO spooling hardcodes the RS232 at >1300/>1340; not patched.
- Device names: DSK1–5, DSK, RD, SP, SP/1, SP/2, SPPIO. Subprograms: 128KOS, RDDIR, PART, ABSP, EMDK, RDTEST, VOL and \x10–\x15.
- **Partitioning.** This is the DSR Myarc shipped with Extended BASIC II. Before RD works, `CALL PART(os, rd, ps)` splits the card: `os` 32 (TI Extended BASIC) or 128 (Myarc XB II), `rd` the RAM disk in K (at most 400), `ps` the print spooler. The DSR wants the three to add up to the card's free memory, which it keeps at >2002 (480 on the 512K card, so `CALL PART(32,400,80)`; 96 on the 128K card, for example `CALL PART(32,64,32)`); any other total, or `rd` over 400, is SYNTAX ERROR (the check at >5580). Until then, `OPEN` on RD gives I/O ERROR 06. `CALL RDDIR` lists the RAM disk.
- The menu stub goes to >6000, so it needs RAM there (Myarc XB II); with a ROM cartridge the "128K BYTE O.S." menu entry doesn't appear.
- **Myarc Extended BASIC II** (the SuperSpace II cartridge `supersp2myxbii.rpk`, disk `XBII211.DSK` in DSK1): menu entry 3 loads `128KOS` and runs Myarc BASIC V2.11 from the card's RAM; its demo starts, FCTN+4 breaks, and RD works from it. It needs the card at **>1000**: the loaded `128KOS` switches banks at CRU >1000 itself (`LDCR` at >7C76, `SBO` at >7F26/>7F42), which the DSR patch can't reach, so at >1900 it crashes after "LOADING EXTENDED BASIC II". Move the TIPI off >1000 first.
- **Keep RAM when off** (a later card kept its RAM with the console off, powered by its own external supply): `MyarcMemory.keepsRAM` saves all 512K to `Application Support/Myarc/myarc.nvram` 5 s after a write, on removing the card and on quit, and loads it once per launch when the card is fitted. Clear RAM… erases it (MCP `ramdisk clear` with `card: myarc`). Off, the RAM lasts until quit (like the 32K); a reset keeps it either way.

## CorComp Memory Plus

No schematic, emulator or published map exists. The model comes from the user's two DSR dumps (16K 27128 EPROM, two 8K banks; disassembled with xdt99 `xda99`), the manual (v3.1) and a photo of the board's top: 74LS259, 74LS379, TMS4500A refresh controller, two rows of eight 41256 DRAMs (the second row socketed: 512K), PALs 16R4 and 12L6.

- Chosen in the Memory Expansion picker (CorComp 256K, CorComp 512K), exclusive with the others. Settings `CorCompMemSize` (256 or 512; unset = off), `CorCompMemCRUBase` (>1000, or >1400 with jumper J1, which makes it the second card: always DSK6; `SettingsModel.freeCorCompCRU` moves it to the free one as for the Myarc), `CorCompMemVersion` ("3.1" default, or "2.42"), `CorCompMemKeepRAM`.
- **DSR:** loose files in the ROMs folder, no zip (`BIOSStore.ROMSet.isLoose`, read by `readLooseFiles`, matched by SHA1 among 16K `.bin` files): `CorComp 256-512K v3.1 PEB firmware.bin` and `CorComp 256-512K v2.42 PEB firmware.bin`. Either is enough; the missing version is disabled in the DSR picker, and without both the CorComp choices are disabled with a caption.
  - v3.1: devices DSKR, DSK1–6, DSK, SD, LOWER, RAMGR. `CALL RAMGR` in TI BASIC, or `CALL INIT :: CALL LOAD("RAMGR")` in Extended BASIC, runs the MANAGEMENT SYSTEM 3.1 menu.
  - v2.42: no RAMGR; `CALL RMGR` in TI BASIC runs RAM-DISK MANAGER 2.42.
  - Both: `DELETE "SD.n"` makes the RAM disk DSKn (default DSK5; DSKR always works). The second ROM bank holds the manager, which is copied to RAM at >A000+.
- **CRU** (relative to the base):
  - bit 0: DSR ROM at >4000;
  - bit 1: the card's RAM on at >2000 and >A000. The DSR turns it off on exit only when power-up found another 32K card; otherwise page 0 stays selected as the console's 32K;
  - bit 3: the second chip row (pages 8–15). Absent on the 256K card: reads there return >FF, which is how the DSR sizes the card (its test at >4798 in v3.1);
  - any write to bits 0–31: latches bit / 4 as the page within the row (the 74LS379 latches the CRU address). The DSR writes 2, 6 … 30 last; v2.42's RAM test does `SBO 0` at R12 + >38, >30 … >00, so bits 0 and 1 latch too, or its test #2 reads the wrong bank;
  - bit 33: the ROM's second 8K bank;
  - bit 32: pulsed at power-up, purpose unknown; ignored.
- **RAM:** 32K pages, page = second row × 8 + latch; >2000–3FFF the page's first 8K, >A000–FFFF the other 24K. The DSR keeps 128 sectors per page (0–31 at >2000). RAM disk: pages 1–15 on the 512K card (1920 sectors, 480K), 1–7 on the 256K (896 sectors, 224K), both as the manual says.
- **First power-up:** with blank RAM the DSR formats the RAM disk and shows its MEMORY PLUS / PRESS ANY KEY screen. A plain reset doesn't.
- **Keep RAM when off** (the card had a power pack): `Application Support/CorComp/corcomp.nvram`, saved 5 s after a write, on removing the card and on quit, loaded once per launch. Clear RAM… erases it (MCP `ramdisk clear` with `card: corcomp`).
- Not emulated: the write-protect switch, a second card at the same time, the stand-alone unit (SAU) case where another 32K exists, and bit 32.
- **v2.42 at >1400:** its manager finds the card by `LI R12,>1000` / `SBO 0` / `CI @>4000,>AA03` (bank 2 at >41F6 and >5BE2), so at >1400 it shows "DSK0" (it prints >2017, which only SD.n sets) and Ram Tests (7) stalls in the console's XML >1A. File access as DSK6 works. That is the ROM; v3.1 at >1400 is fine.

## Foundation 128K

From the manual (`library/manuals/HARDWARE/MEMORY/foundation 128k card doc.pdf`) and three DSRs, `foundation_dskx.bin`, `foundation.bin` and `F-XB212.ROM` (`docs/roms.md`). `FoundationMemory.versions` lists them; Settings > Memory's Foundation DSR picker (`FoundationMemVersion`: `dskx`, `mem96` or `myarc`) chooses, and the first one found is used when that one is missing; MAME has no such card.

- Chosen in the Memory Expansion picker (Foundation 128K, `FoundationMemEnabled`), exclusive with the others. The DSR has CRU >1E00 built in, so there is no address choice, and it clashes with anything else there.
- **CRU:** bit 0 the DSR ROM, bits 1 (worth 1) and 2 (worth 2) the bank. The DSR's `LDCR R3,2` at >43EE, base >1E02, has the same order. A reset selects bank 0.
- **RAM:** four 32K banks, >2000–3FFF the bank's first 8K, >A000–FFFF the other 24K. Bank 0 is the console's 32K. It isn't kept between launches (the card had no battery); a reset keeps it.
- **DSR `foundation_dskx.bin`** (the manual's Disk File Emulator): everything below, plus `DSKX.name`, three files in banks 1–3 (the lowest free one is used), and `MMM`, the memory manager. `SAVE`, `OLD`, `RUN`, `DELETE`, sequential and relative files and `EOF` work. A fourth file gives error 4, a missing one 7, reading past the end 5. `DSKX` files and `MEM96A`–`C` are the same RAM. `MMM` draws with its own character offset, so `read_screen` shows dots: use `screenshot`. Its file number needs Enter. It checks `MEM96C`'s 24K properly (I/O ERROR 35 past the end), but `MEM96` record 352 of 255 bytes still lands on its own data and stops the BASIC program with no error.
- **DSR `foundation.bin`:** `MEM96` (banks 1–3, 88K), `MEM96A`, `MEM96B`, `MEM96C` (one bank each) and `MEMINIT`. Only fixed-length records, by OPEN, CLOSE, READ and WRITE; the other operations give error 3 (I/O ERROR 63 for SAVE).
  - Its own code and data are at >E000–FFFF in bank 3, copied there when >E100 isn't >AA55; `MEMINIT` clears that word.
  - It checks record numbers against 32K for `MEM96C`, though that has 24K, and against 90112 bytes for `MEM96`. So a record past the end can overwrite the DSR's code and crash the console (`MEM96C`, 128-byte record 192). That is the ROM.
  - `DSKX` is in its device list but has no working code: `LOAD` and `SAVE` go to the error exit at >4474, and its size table entry is missing.
  - >5080–58A3 is a leftover: byte for byte the same as `F-XB212.ROM` there, and nothing in the headers points to it.
- **DSR `F-XB212.ROM`:** Myarc's 512K DSR changed for this card: CRU >1E00, two bank bits, 96K past the console's 32K. `library/manuals/HARDWARE/MEMORY/F-XB212.asm` assembles to it (`xas99.py -R -b`, then pad with >FF to 8K).
  - `CALL PART(os,rd,ps)`: `os` is 32 or 128, and `os` past its first 32K, `rd` and `ps` must add up to 96 (`CALL PART(32,64,32)`); other totals give SYNTAX ERROR. Then `RD.name` is a RAM disk with programs and data files, and `CALL RDDIR` lists it. Files survive a reset. `CALL RDTEST` tests all four banks and erases them.
  - The spooler's names (`SP`, `SPPIO`) are in the ROM but not linked into its device list, so its share of the RAM does nothing. `EMDK` and `ABSP` are untested, and so is whether `VOL` renames the disk.
  - Myarc Extended BASIC II 2.12 (`XBII212.DSK`) runs from it: a SuperSpace cartridge (`supersp2myxbii.rpk`) adds "128K BYTE O.S." to the menu. Once loaded it stays in the card's RAM over a reset. 2.11 is untested.
- `foundation_M21.bin`, found with it, is Myarc's `myarc512k_xb2_dsr.bin`.

## Horizon RAMdisk 4000B

- Settings > Memory, Horizon group. Keys: `HorizonEnabled`, `HorizonCRUBase` (default >1200), `HorizonChipSize` (128 or 512 KB chips), `HorizonChipCount` (0–32 in fours, default 16), `HorizonDSR32K` (ROS 8K or 32K), `Horizon32K` (on-card 32K, only with Memory Expansion None), `HorizonRAMBO`. Only the 4000B; no 1000/2000/3000.
- **Split** (`HorizonSplit`: `single`, `dual`, `phoenix`; `HorizonPhoenixCRUBase` >1400 or >1600). From the Software Developer's Guide to the HRD4000B v1.1, not MAME. A split card is two halves with their own ROS and RAM: the Phoenix half has sockets M0–M7 and M16–M23 and the ROS chip's first 16K, the normal half M8–M15 and M24–M31 and its last 16K. The half takes the place of bank bit D (CRU bit 10 with 128Kx8 chips, bit 12 with 512Kx8), which is then ignored. So with 8 chips or fewer the normal half has no RAM, and the ROS chip is always the 32K one.
    - `dual` (JP2): the two halves answer at `HorizonCRUBase` and `HorizonPhoenixCRUBase`. They share the latches: SBZ 0 at either base turns the card off, and SBO 0 at the other shows the other half.
    - `phoenix` (JP2 and JP4, for old Geneve software): only `HorizonPhoenixCRUBase` answers. A write to bits 0–7 picks the normal half, one to bits 8–15 the Phoenix half.
    - JP4 without JP2 isn't offered: the guide calls it not really useful. GENCFG's notes say current MDOS doesn't work with a Phoenix card; use an unsplit one there.
    - `cruAddress` is the first base and `phoenixCRUAddress` the second (`dual` only), so the card has two entries in `dsrMemory`. `writeDeviceCRUBit` calls `selectHalf` before the latch write.
    - MAME's `get_address_prefix` clears every bank bit but D (`m_bank &= 0x08`, though its comment says "Clear the D bit"), so a split card there reaches 1 or 2 chips. TiMac follows the guide. A random test of CRU writes and memory accesses gives the same reads in MAME for an unsplit card, and for a split one once the test's model has that bug; without it, the model matches TiMac.
- **Hide switch** (SW2, `HorizonHidden`): holds both latches clear, so the ROS, pages and RAMBO are off and CRU writes do nothing. It works at once, without a reset (`MemoryBus.hideHorizon`). RAM is kept, and the on-card 32K stays on.
- CRU: two 74LS259 latches, bits 0–7 and 8–15 (`writeCRUBit`, names in `cruBitName`). Bit 0 maps the card at >4000: >4000–57FF the ROS, >5800–5FFF a 2K page. Page and bank come from the other latch bits as MAME `get_address_prefix` (128Kx8 and 512Kx8 layouts). Bit 15 (q7 of latch 2) enables RAMBO.
- **RAMBO** (with the option on and q7 set; bit 0 isn't needed, as in MAME): >6000–7FFF maps four 2K-page groups, page `(page & ~3) | a3a4` with A3/A4 swapped (+0, +2, +1, +3). Overlap follows MAME's datamux: reads come from the Horizon, over any cartridge, GRAM Kracker, FinalGROM 99 or StrangeCart; writes go to the Horizon *and* the cartridge/GRAM Kracker, so bank latches still see them (`MainMemoryPool.ramboWrite`). The IDE card's RAMBO (CRU bit 4) goes through the same `RAMBOCard` list (`MainMemoryPool.ramboCards`, `docs/ide.md`).
- On-card 32K: its own 32K, sections as MAME `horizon.cpp`; part of the NVRAM file.
- **ROS 8.42c power-up needs 32K that is already on.** It copies code to >A3A0 (>43C4–>43D4, table at >5D84), then runs `SBZ 0`, `B *R2` from its workspace at >83E0 (`B R0` at >43E4). With no 32K at >A000 the CPU reads >FFFF there and ends up looping through >0004–>0012 at the title screen. That happens with Memory Expansion None, and with the CorComp card at a higher CRU base than the Horizon (CorComp >1400, Horizon >1200): the CorComp's RAM is off from reset until its own power-up turns it on, which runs after the Horizon's. Fix: put the Horizon above the CorComp (>1600 boots, both cards' disks listed), the CorComp at >1000, or use the Horizon's own 32K. The console's 32K and the Myarc card are on from reset, so they don't hang.
- **Persistence**, NVRAM-style: `Application Support/Horizon/horizon.nvram`, MAME's layout (RAM then the ROS). Saved 5 s after a change, on disable and on quit (`applicationWillTerminate`). Clear RAM…, Save RAM… and Restore RAM… in Settings; MCP `ramdisk clear/save/restore`.
- The ROS window and pages are editable in the Memory Explorer while paused (`MemoryBus.canEditCPUByte`).

## PGRAM and HSGPL

`PGRAMCard.swift` (MAME `pgram.cpp`) and `HSGPLCard.swift` (MAME `hsgpl.cpp`), both LGPL-2.1+. Settings > Cartridges and MCP `gromcards` go through `SettingsModel.setGROMCards`; `cruConflict` knows both.

- **GROM ports** (`GROMPortCard`): `MemoryBus.readGROM` and `writeGROM` give every access to the fitted cards, whose answer wins over the console's GROMs and the cartridge (MAME's datamux order). They keep their own address counters. >6000 goes through `RAMBOCard`, which also wins over the cartridge.
- **PGRAM:** CRU >1000 or >1200 to >1700 (default >1700, the manual's advice). Bits: 0 DSR RAM, 1 GRAM and RAM, 2 write protect, 3 and 4 lock the low or high 8K when off. With both on, a write to >4000 or >6000 picks the bank by address bit 1, after the write itself. The bank is shared by DSR and RAM. There is no GRAM address read: the console's GROMs answer it.
  - MAME lets GRAM be written while protected; the manual says bit 2 protects all of the card, so ours does.
  - MAME's CRU latch (LS259) takes the previous card's bit first when selected again. That is a slip in MAME, not copied.
  - Clock: MM58167A at >8640 to >867E, even addresses, on the Mac's clock plus an offset (`HostClock`). Register 0's digit is in the high nibble, as in the data sheet. No interrupts: the card doesn't connect them.
  - File: `Application Support/PGRAM/pgram.nvram` (GRAM 3, GRAMs 4-7, DSR and RAM, then the clock's setting as JSON).
- **HSGPL:** CRU >1B00. Port numbers are address bits 2 to 9: 0-15 GROM banks, 16-23 DSR, 24-31 ROM, 32-33 GRAM, 48-49 RAM. A GROM or GRAM access also selects the module bank that >6000 shows.
  - Real GROMs answer at every base, so the console's GROMs must be in all 16 flash banks. Bytes at g>6000 that differ between banks make the console look for a module library (blank menu, also in MAME).
  - Flash: `AT29C040A`, 512K, 256-byte sectors, 7 ms a sector as MAME. One file per chip under `Application Support/HSGPL`, MAME's names and layout (two bytes of flags, then the chip), so MAME's nvram files load as they are. A new chip is >FF; MAME's is 0.
  - GRAM and RAM aren't battery-backed: they last until TiMac quits.
- **Step Back** stops at a GROM access while the PGRAM is mapped in, and at every GROM access with the HSGPL.
- **PGRAM software** (tested with WHTech's `S421.DSK`, volume PGSYSTEM):
  - Set-up: Extended BASIC runs the disk's `LOAD`. Choose 1 (Initialize DSR Memory), then 2 (Load Memory Image) with the card's CRU base and `DSK1.PGDSR`, and wait for the menu. After a reset, `CALL PG` in TI BASIC opens the card's menu.
  - It loads modules in GRAM Kracker format. Type the whole name (`DSK1.PARSEC`): the `DSK` shown is typed over.
  - The loader stops at "Loading...." while a TIPI is on. It searches from >1200 up, meets the TIPI's `DSK1` at >1800 before the disk controller at >1100, and its place in R10 is lost. Turn the TIPI off for it.
  - Leftovers in GRAM can keep the console from its title screen. **Clear** empties the card.
  - The clock chip has no year: the DSR keeps it, and starts at 88, in MAME too.
- **HSGPL software** (tested with MAME nvram sets of a card with DSR and GROMs, `hsgpl40` and `hsgpl80`): the title screen's key picks the GROM base (0-9, A-F). `CALL HSGPL` in TI BASIC opens the loader (v1.06), which writes modules into the flash; it needs 32K. The 80 set's loader needs a V9938.
- **HSGPL control program:** SNUG's `HSGPL80` control program (E/A option 5) needs a V9938, so run it on the 4A with EVPC, with the card's switch at Flash; it stops with "Wrong VDP-Type !" otherwise. The SGCPU always has the card (`docs/console-vdp.md`). The program's Hardware page shows `????` for chips U4 and U1, in MAME too.

## Save state

`MemoryBus.SavedState.myarcMemory` (bank, RAM), `.corcompMemory` (RAM on, row, page, ROM bank, RAM) and `.horizon` (latches, half, RAM and ROS, on-card 32K) and `.pgram` (RAM, latches, clock) and `.hsgpl` (latches, GRAM, RAM, flash commands in progress; not the flash) are optional: saved when the card is on, restored when present and the card is on.

## Tests

`tests/memory-cards/README.md`.
