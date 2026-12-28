# Nouspikel IDE card

Thierry Nouspikel's IDE card: two ATA drives, 512K of battery-backed SRAM that holds the DSR, and a clock chip. TiMac runs Fred Kaal's IDE DSR v18 (`IDEDSR18.dsk`: `IDELOAD`, `IDETEST`, `IDEDRIVE`) and his utilities Du2k v3.1, Dm2k v4.0 and CopyFat v1.3. Behavior reference: MAME `bus/ti99/peb/tn_ide.cpp` (LGPL-2.1+), `machine/bq4847.cpp`, `bq48x2.cpp`, `rtc65271.cpp`, `atahle.cpp`, `atastorage.cpp` (BSD-3-Clause). TI-99/4A mode only (SW2 = TI99; no Geneve decoding).

## Files

| File | What |
|---|---|
| `Emulator/NouspikelIDE.swift` | The card: a `DSRMemoryPool` and `RAMBOCard`; CRU latch, decoding, the 74543 latches, interrupt, SRAM file, volumes, saved state |
| `Emulator/ATADrive.swift` | `ATAImage` (`RawATAImage`, `CHDATAImage`, `openATAImage`) and `ATADrive`, the task file and commands |
| `Emulator/RTCChips.swift` | `HostClock`, `BQ4847`, `BQ48x2` (bq4842/bq4852 register logic over the SRAM), `RTC65271` |
| `Emulator/HFDC/IDEVolume.swift` | `IDEVolumeFormat`: an empty volume for New IDE Image (also built into Quick Look) |
| `MCPIDETool.swift` | The MCP `ide` tool |
| `Views/SettingsView.swift` | `IDESettingsGroup` in Settings > Disks |
| `Views/DiskCommands.swift` | IDE Master/Slave in the Disks menu and the title bar drive icons |
| `Views/DiskExplorerView.swift` | `IDECardTabView`, `IDEClockTabView` |

Settings keys: `IDEEnabled`, `IDECRUBase` (default >1000; `SettingsModel.freeIDECRU` moves it when turning the card on and the TIPI or another card holds it), `IDEClock` (0 RTC-65271, 1 bq4847 default, 2 bq4842, 3 bq4852), `IDEBookmark1`/`IDEBookmark2` (master, slave). `MemoryBus.fitMemoryCards()` fits it; `cruConflict` knows it as "IDE card".

## Decoding (as `tn_ide.cpp`)

- CRU write bits 0–7 go to an LS259: 0 card on (SRAM at >4000), 1 registers at >4000–40FF when it equals the map switch (`mapsSRAMAtBoot`, true: SRAM at power-up), 2 page select by writes (`page = (addr & >7E) >> 1`), 3 the page at >4000–4FFF too (else page 0), 4 RAMBO (the page at >6000–7FFF), 5 SRAM write protect, 6 IDE interrupt enable, 7 drive reset (not emulated, as in MAME). Reads: 0 IDE interrupt, 1 map switch, 2 clock interrupt (1 = none), 3 always 1, 4 and 5 the latch.
- Registers (>4000–40FF, mirrored by A8): XRAM >4000–401F/>4080 (RTC-65271 only), clock >4020–403F (bq4847 register `(off & >1E) >> 1`; RTC-65271 index at A11 = 0, data at A11 = 1; nothing for the bq48x2), CS1 command block >4040–405F, CS3 control block >4060–407F, register `(off >> 1) & 7`.
- On a Geneve the card's switch is on Geneve: the even byte comes first (`isEvenByteFirst`; see **Cards** in `docs/geneve.md`).
- The 74543 latches: the TI reads and writes the odd byte first. A read of the odd byte in the lower half (>4040–404F, >4060–406F) fetches the drive's word; the upper half doesn't, so read-before-write (the CPU reads the word before a byte write) leaves the drive alone. The even byte is the ATA low byte, so sector bytes come out in order. A write of the odd byte latches it; the even byte sends the word. `MemoryBus.writeByte` already does read-before-write, so a MOVB sends both bytes.
- SRAM address `(addr & >1FFF) | (page << 13)`. With a bq4842 or bq4852 the chip is the SRAM (128K, mirrored, or 512K) with its registers in the top 16 bytes (register = `memSize - 1 - address`, control W >80 and R >40 freeze the time registers).

## Drives

`ATADrive` keeps the task file and runs each command at once: the TI polls BSY/DRQ and sees it done, so no CPU stall is needed. READ (20/21/C4), WRITE (30/31/C5), VERIFY (40/41), IDENTIFY (EC, model "TiMac IDE Disk", words 60–61 the LBA size), INITIALIZE DEVICE PARAMETERS (91), DIAGNOSTIC (90), recalibrate/seek/idle/standby/set features/set multiple accept; anything else aborts. LBA or CHS (with the logical geometry from 91). Both drives see every register write; only the drive the DEV bit selects executes and answers. INTRQ goes to INTA through `TMS9901CRU.setPeripheralInterrupt(.ide, …)` while bit 6 is on and nIEN is off.

Images: raw (`RawATAImage`, any size, fake 16 heads × 63 sectors) or a MAME CHD with GDDD metadata and 512-byte sectors (`CHDATAImage`; other sector sizes are refused). To make one without chdman: `CHDFile.createHardDisk(…, sectorBytes: 512)` then `writeUnits`.

Activity (`driveActivity`, two entries) and `now` (the card's own emulated time, advanced in `MemoryBus` advance, since the HFDC scheduler only runs with the HFDC) drive the title bar lights and the Disk Explorer's dots. Commands go to `DiskCommandLog` as "IDE master"/"IDE slave".

## Clocks

All four keep the Mac's time plus an offset the TI sets (`HostClock`), so they run while TiMac is quit. Setting the bq4847's UTI or the bq48x2's R/W bit freezes the registers at the current time (the loader's probe reads seconds this way); clearing W applies the written time. shortcut: no alarm, periodic or watchdog interrupts; the DSR doesn't use them.

The loader probes the bq4847, then the bq4852, and loads `IDE-BQ4852` over the clock functions at >4D00 for the bq4852. Its probe and loading run with interrupts off, so the key-click tone started just before (tone 1, 1398 Hz) keeps sounding until the menu returns, as on a console. A bq4842 or RTC-65271 works at the register level only; DSR v18 has no code for them.

## SRAM file

`Application Support/NouspikelIDE/ide.nvram` in the container: the 512K SRAM, then the clock state as JSON. Saved 5 s after the last write and at quit. `hasDSR` is `sram[0] == >AA`. Import SRAM loads up to 512K and resets; Clear SRAM erases and resets.

## Volumes and partitions

A volume is the HFDC/SCSI layout in 256-byte TI sectors, two per 512-byte drive sector (Du2k appendices D–H): VIB at TI sector 0 (name, total AUs at 10, >64 at 13, sectors/AU − 1 in the high nibble of 16, FDR AU at 24 = >40 / sectors per AU), AU bitmap in sectors 1–31 (AUs past the end marked used), a mirror of sectors 0–31 at 32–63, empty FDIR at the FDR AU. At most >F800 AUs, so up to 260 MB (>7C000 drive sectors). New IDE Image output is byte-identical to Du2k's Initialize of the same size.

A partition table (Du2k option 2) is drive sector 0 with "*TI99FSPT*" as the name, >FFFF at 10, "PT" at 14, and eight entries at 24 + 8n (32-bit start, 32-bit count, in 512-byte sectors; the first partition starts at 1). `NouspikelIDE.volumes` numbers them IDE1–IDE8, the master's first, as the DSR does; a drive without a table is one volume.

Du2k's partition screen right after a reset shows the master's size for the slave until the slave has been opened in option 4 (Initialize); both drives answer IDENTIFY correctly (traced with breakpoints on >4040–40FF), so this looks like Du2k's own state. Not compared with MAME.

## Quick Look and the Disk Explorer

`IDEVolumeFormat.partitions` (shared by `NouspikelIDE.volumes` and the preview) reads the partition table; `IDEVolumeSectors` reads a volume's TI sectors from 512-byte drive sectors. `TIDiskCatalog.readIDE(url:)` catalogs each volume of a 512-byte-sector CHD or a raw `.hda` (`com.webdeck.timac.ide-image`, an imported type the extension claims). `.img` is the system's `com.apple.disk-image-udif`, shared with `.dmg`, so it isn't claimed. `IDEVolumeFormat.isVolume` (sectors per AU 1–16 and the root's FDR at AU >40 / sectors per AU, as the DSR's power-up checks) keeps a FAT drive or an uninitialized partition from being read as a floppy VIB. The preview then says "No TI-99 file system found", and the Disk Explorer lists the device as "not a TI volume". Quick Look caches a file's preview, so after a rebuild preview a fresh copy.

## Utilities

- **Dm2k** copies files between floppies and IDE volumes (Src `DSK1`, A, C, Dst `IDE3`).
- **IDEDRIVE** runs INIT PARAMETERS, DIAGNOSTIC (result 01) and IDENTIFY with no errors. Its hex dump shows words 60–61 as >0000 >0001 for a 65536-sector drive, but its "Capacity in sectors" line prints >01000000: it shows the two words without swapping their bytes. That is IDEDRIVE's display, not the drive.
- **DSK1 emulation** (`CALL IDEDSK(1)`, the card's CRU below the disk controller's): `OLD DSK1.X` loads `IDE1.DSK1.X`, and `SAVE DSK1.X` replaces it when it's there; the floppy isn't touched. `CALL IDEDSK(0)` sends DSK1 back to the floppy (I/O ERROR 07 for a file only on IDE). The setting is kept in the SRAM.
- **Import SRAM** with an image built on the Mac from the DSR's page files works: each `IDE-Pnnx` file (V9T9, then E/A 5 header: flag, length of the data after it, address) goes in page nn (decimal) at offset nn × 8K + (address − >4000) & >1FFF, and `IDE-BQ4852` in page 0 at >0D00. The DSR runs from it with its options at their defaults (DSK1 emulation on).
- **IDETEST** passes all nine tests, including the bq4852 probe. Its test 9 writes every SRAM page but the last (the clock's), so it erases the DSR: reload it with `IDELOAD` afterwards.
- **CopyFat** reads a FAT16 drive on the IDE card. It checks the boot sector, lists V9T9 files as TI types and copies them to a TI volume. It writes a `.DSK` image to a floppy of the same size. `hdiutil create -size 32m -fs "MS-DOS FAT16" -volname CF32 -layout NONE x.dmg` makes a raw FAT16 image; rename it `.img`, then attach it with `-imagekey diskimage-class=CRawDiskImage` to add files.
- **CopyFat on FAT32** (a 64 MB `hdiutil` image, `-fs "MS-DOS FAT32"`): the info screen says FAT32, a V9T9 file copies to IDE1, and a `.DSK` in a subdirectory copies to a floppy byte for byte. In its path field, FCTN-3 erases the old path; typing without it appends.
- **Card subprograms in Extended BASIC** (`CALL IDEDIR` and the rest) work only in immediate mode: in a program they give SUBPROGRAM NOT FOUND, as the disk controller's `CALL FILES` does. That is XB's rule, not the card's.
- **RTC-65271 and bq4842**: DSR v18 doesn't drive them, so `tests/ide/clk.a99` does (xas99 `-R -i`, E/A 5). It sets 20 Dec 2026 11:30:00 on both and loops, copying RTC registers 0–13 to >2000 and the SRAM's >5FF0–5FFF (page 15, the bq4842's registers) from >200E. Both keep the time, tick and fill in the day of week (1, Sunday). The four chips share one host clock offset, so a time set on one shows on the others.
- With the TIPI at >1000, CopyFat's disk-image copy never reaches the floppy controller. CopyFat writes each sector with level-2 subprogram >10. The TIPI DSR (`hardware/dsr/level2.a99`) claims that call for every drive and returns an error for an unmapped one, which CopyFat ignores. The copy then ends with no message and DSK3 is unchanged. This matches the hardware (see **Level-2 sector calls claim every drive** in `docs/tipi.md`). Turn the TIPI off or move it above the disk controller's CRU base.

## Testing

`tests/ide/README.md`. Test disks (git-ignored) are in `library/disks/COLLECT/ide/`: `IDEDSR18.dsk`, `DU2K31.dsk`, `DM2K40.dsk`, `COPYFAT13.dsk`, and `fat16.img` (FAT16 with `IDETEST`, `DM2K` and `DSK\IDEDSR18.DSK`).
