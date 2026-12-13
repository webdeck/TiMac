# Memory cards with RAM disks

Two PEB memory cards, besides the TI 32K and the SuperAMS (`SAMSMemory.swift`):

| Card | File | Port of |
|---|---|---|
| Myarc MEXP-1, 128K or 512K | `TiMac/Emulator/MyarcMemory.swift` | MAME `myarcmem.cpp` (LGPL-2.1+, Michael Zapf) |
| Horizon RAMdisk 4000B | `TiMac/Emulator/HorizonRAMDisk.swift` | MAME `horizon.cpp` (LGPL-2.1+, Michael Zapf) |

Both are `DSRMemoryPool`s fitted by `MemoryBus.fitMemoryCards()`. That runs at start-up, after `moveTIPI` and `selectDiskController`, and after any change in Settings > Memory Exp or MCP `ramdisk set`; every change resets the console. `fit` refuses a CRU slot already held by an enabled card or the TIPI, and logs a warning. `SettingsModel.cruConflict` checks the TIPI, the disk controller (>1100), the SuperAMS (>1E00), the Myarc and the Horizon before saving, and says which one to move.

CorComp 256K/512K: not emulated; no public map or DSR. See `docs/follow-ups.md`.

## RAM above the console

`MainMemoryPool.cardRAM` (`ExpansionRAM`) is the card answering >2000–3FFF and >A000–FFFF: the Myarc, or the Horizon's on-card 32K. It is checked after the SuperAMS. The 32K write guard is skipped while one is set.

`PagedCardRAM` (SAMS, Myarc, Horizon) gives the Memory Explorer its "<name> Page" views: `cardRAMStatus` (name, mode, page size, page count, blocks and their pages) and `physicalByte`/`setPhysicalByte`. `MemoryBus.pagedCards` lists the enabled ones.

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

## Horizon RAMdisk 4000B

- Settings > Memory Exp, Horizon group. Keys: `HorizonEnabled`, `HorizonCRUBase` (default >1200), `HorizonChipSize` (128 or 512 KB chips), `HorizonChipCount` (0–32 in fours, default 16), `HorizonDSR32K` (ROS 8K or 32K), `Horizon32K` (on-card 32K, only with Memory Expansion None), `HorizonRAMBO`. Only the 4000B; no 1000/2000/3000, Phoenix, Geneve mode or hide switch.
- CRU: two 74LS259 latches, bits 0–7 and 8–15 (`writeCRUBit`, names in `cruBitName`). Bit 0 maps the card at >4000: >4000–57FF the ROS, >5800–5FFF a 2K page. Page and bank come from the other latch bits as MAME `get_address_prefix` (128Kx8 and 512Kx8 layouts). Bit 15 (q7 of latch 2) enables RAMBO.
- **RAMBO** (with the option on and q7 set; bit 0 isn't needed, as in MAME): >6000–7FFF maps four 2K-page groups, page `(page & ~3) | a3a4` with A3/A4 swapped (+0, +2, +1, +3). Overlap follows MAME's datamux: reads come from the Horizon, over any cartridge, GRAM Kracker, FinalGROM 99 or StrangeCart; writes go to the Horizon *and* the cartridge/GRAM Kracker, so bank latches still see them (`MainMemoryPool.ramboWrite`).
- On-card 32K: its own 32K, sections as MAME `horizon.cpp`; part of the NVRAM file.
- **Persistence**, NVRAM-style: `Application Support/Horizon/horizon.nvram`, MAME's layout (RAM then the ROS). Saved 5 s after a change, on disable and on quit (`applicationWillTerminate`). Clear RAM…, Save RAM… and Restore RAM… in Settings; MCP `ramdisk clear/save/restore`.
- The ROS window and pages are editable in the Memory Explorer while paused (`MemoryBus.canEditCPUByte`).

## Save state

`MemoryBus.SavedState.myarcMemory` (bank, RAM) and `.horizon` (latches, RAM and ROS, on-card 32K) are optional: saved when the card is on, restored when present and the card is on.

## Tests

`tests/memory-cards/README.md`.
