# TI994A

A TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI.

## Hardware emulated

| Component | File | Notes |
|---|---|---|
| TMS9900 CPU | `TI994A/Emulator/TMS9900CPU.swift`, `TMS9900Instruction.swift` | |
| VDP | `VideoDisplayProcessor.swift`, `PICO9918VDP.swift`, `TMS9918AVDP.swift` | pico9918-core (TMS9918, TMS9918A, F18A, PICO9918, PICO9918 PRO) or the built-in Swift TMS9918A; see **VDP** below |
| TMS9919 sound chip | `TMS9919Sound.swift` | Derived from MAME `sn76496.cpp` |
| TMS5200/TMS6100 Speech Synthesizer | `TMS5220Speech.swift` | Ported from MAME `tms5220.cpp`, `tms5110r.hxx`, `tms6100.cpp` (BSD-3-Clause) |
| TMS9901 CRU | `TMS9901CRU.swift` | Interrupts and timer match MAME `tms9901.cpp` |
| Keyboard | `KeyboardMatrix.swift` | |
| Joysticks | `GameControllerJoysticks.swift` | Game controllers via the GameController framework |
| Mechatronic mouse | `MechatronicMouse.swift` | From MAME `mecmouse.cpp`, with the adapter's flip-flop instead of MAME's axis swap; see **Joysticks** |
| TIPI DSR | `TIPIDSR.swift` | Talks to a TIPI over WebSocket |
| 1 MB SuperAMS | `SAMSMemory.swift` | Follows MAME `samsmem.cpp`; CRU >1E00, bit 0 = mapper registers at >4000, bit 1 = mapping mode |
| Memory map | `MemoryBus.swift` | Console ROM/GROM, 32K expansion, modules, and memory-mapped I/O at >8400–>9FFF |
| TI Disk Controller | `HFDC/TIDiskController.swift`, `FD1771.swift` | Ported from MAME `ti_fdc.cpp` and `wd_fdc.cpp` (FD1771 only); shares the HFDC's drives, see below |
| Myarc HFDC | `HFDC/MyarcHFDC.swift`, `HDC9234.swift`, `MM58274C.swift` | Ported from MAME `hfdc.cpp`, `hdc92x4.cpp`, `fdc_pll.cpp`, `mm58274c.cpp`; drives and formats below |
| FinalGROM 99 cartridge | `FinalGROM99Board.swift` | Ports the cartridge's CPLD (`vhdl/src/basic.vhdl`) and microcontroller (`avr/loader.c`) from github.com/endlos99/finalgrom99 |

- **ROMs:** the app bundles none. `BIOSStore` (`Models/BIOSStore.swift`) reads MAME's ROM set zips from a folder the user chooses, kept as a read-only security-scoped bookmark (`BIOSFolderBookmark`). MAME's own `~/.mame/roms` works. The repo's top-level `roms/` folder is git-ignored and is the place for a local set: ROMs must never be committed (they were expunged from the history).
  - First launch (no bookmark), or a saved folder that's gone or whose zips no longer check out: the emulator window's `onAppear` runs `BIOSStore.chooseFolderAtLaunch` (an `NSOpenPanel` opened at `~/.mame/roms`, then an alert to choose again or quit) before resuming the CPU. Settings > BIOS shows each set's status and changes the folder; `MemoryBus.loadBIOS()` then reloads every ROM inside a system reset's `prepare`.
  - The zips are read into memory with `ZipArchive`, and each ROM is found by the SHA1 of its contents, whatever its name in the zip. `ti99_4a.zip` is required; without the others, speech, the HFDC or the TIPI has no ROM (the DSRs read >00/>FF, so the console finds no card).
  - `ti99_complete.zip` (MAME's TI-99 sets, each a zip inside it) also works: a set's own zip in the folder is read first, and the complete zip's copy is used when that one is missing or lacks the ROMs. Settings then shows "Found in ti99_complete.zip".
  - `ti99_4qi.zip`: `994qi_grom0.u29`, the 4QI's GROM 0 (its CPU ROM and GROMs 1–2 are the 4A's). `ti99_4.zip`: `994_rom_hb/lb.u610/611` and `994_grom0–2.u500–502`. Neither is required; without them Settings disables that console.
  - `ti99_4a.zip`: the console ROM as two 4K halves, `994a_rom_hb.u610` (even bytes) and `994a_rom_lb.u611` (odd), interleaved on load like ROM_LOAD16_BYTE; the 6K GROMs `994a_grom0.u500`–`994a_grom2.u502`. A 6K TMC0430 answers >1800–>1FFF with the OR of the bytes at >0800 and >1000 below, so the loader builds that part.
  - `ti99_speech.zip`: `cd2325a.vsm` and `cd2326a.vsm`, 16K each, joined into the 32K speech ROM. They're in chip bit order (first byte >55). `TMS5220Speech.loadROM()` swaps it under the SDL audio lock.
  - `ti99_fdc.zip`: `fdc_dsr.u26` and `fdc_dsr.u27`, the TI Disk Controller's 8K DSR (4K each).
  - `ti99_hfdc.zip`: `hfdc_dsr.u34`.
  - `ti99_tipi.zip`: any of three DSRs, preferred in this order: a 2024 build (`roms/ti99_tipi.zip`, as `tipidsr.u2`), MAME's `tipidsr_2023.u2`, MAME's 2021 `tipidsr.u2`.
- **Cartridges:** every cartridge is an `.rpk` file, inserted with **Emulator > Open Cartridge…** (⌘O) and restored at launch through a security-scoped bookmark (`loadedModuleBookmark`). On first launch no cartridge is inserted.
  - **Opened from outside:** `.rpk` is a document type (`CFBundleDocumentTypes`, Viewer), so Finder and `open -a TI994A cart.rpk` hand it to `AppDelegate.application(_:open:)` (attached with `@NSApplicationDelegateAdaptor`) → `CartridgeModel.openCartridgeURL`. The delegate gets every file opened at once, which SwiftUI's `onOpenURL` doesn't (it passed only the first), so it's used instead. Launch Services grants the sandbox access, and the bookmark saved for it restores the cartridge at the next launch. One opened within 5 s of launch replaces the restored cartridge without asking; later ones confirm as Open Cartridge… does. While an alert or panel is up, it waits for it to close (`NSApp.performWhenNoModal`), so several files opened at once ask in turn.
  - **Insert FinalGROM99** (⇧⌘O, also a button in Settings > FinalGROM99) inserts the FinalGROM 99 built into the app. It's remembered with the `LoadedModuleIsBundledFinalGROM99` flag instead of a bookmark (the bundle's path changes with updates); a restored bookmark to any other `finalgrom99` .rpk switches to the built-in one. `CartridgeModel`'s `init` restores the cartridge, which resets the system and refreshes the UI, so `refreshAllModels` waits for `CartridgeModel.isInitialized` before reaching for `CartridgeModel.shared` (doing so inside its own initializer deadlocks).
  - **Module Explorer** (⌘9, `ModuleExplorerView`/`ModuleExplorerViewModel`): the inserted cartridge's .rpk description (`Module.catalog`, an `RPKCatalog` read when the module is), the board's live state, and every ROM, GROM and RAM bank (`CartridgeBank`), each with its header's first program; a dot marks the banks the board has selected. The selected bank shows its header and a 256-byte dump.
    - `Module.inspectionBanks()`/`isMapped`/`inspectByte`/`inspectWrite`/`inspectionStateRows()` cover address-paged ROM and GROMs, and pass the rest to the board (`CartridgeBoard`'s overridable versions, per subclass). Bank lists, mapping and state are read under `TMS9900CPU.synchronized`; bytes without the lock, as the other dumps do.
    - ROM and GROM are read-only. Cartridge RAM (Mini Memory, SuperSpace, MBX, and the FinalGROM 99's RAM half-banks in RAM mode and GROMs in GRAM mode) is edited while paused, straight into the RAM without bus side effects. In RAM mode each FinalGROM 99 bank is listed as a ROM half-bank at >6000 (read-only, marked by the >60xx bank) and a RAM half-bank at >7000 (marked by the >68xx bank).
    - A FinalGROM 99 in its browser shows the browser (SRAM bank 0, with its entries), the GROM 3 wrapper and the help viewer from the .rpk, plus its state, folder and entry count. Running an image, it shows the image's name, files, sizes, mode and banks (SRAM, as the CPLD pages them).
  - `CartridgeModel` owns the inserted `Module` (`Module.swift`). `RPKModule.swift` reads the file, using the minimal ZIP reader in `ZipArchive.swift`.
  - The **Emulator** menu also has Pause/Resume (⌘P), Step, Reset Console (⌘R) and Reset FinalGROM99 (⌥⌘R). Both menu resets ask for confirmation first (an `NSAlert` in `EmulatorCommands`); Settings' folder change resets the FinalGROM 99 without asking.
  - All of MAME's RPK PCB types load. `standard`, `paged`, `paged378`, `paged377`, `paged379i` (inverted banks) and `gromemu` use `Module`'s address-latched banking.
  - `paged12k`, `minimem`, `super`, `mbx`, `paged7` and `pagedcru` decode >6000->7FFF themselves in `CartridgeBoards.swift`. `MainMemoryPool` passes ROM-space writes with their values, and `MemoryBus` passes CRU bits to the module (`super` and `pagedcru` use R12 >0800, bits >400 and up).
  - Cartridge RAM is only accepted on `minimem`, `super` and `mbx`. Persistent RAM is saved to `Application Support/NVRAM/<rpk name>/<file>` when the module changes and when the app quits.
- **FinalGROM 99:** `FinalGROM99.rpk` (`TI994A/Resources/`, bundled with the app) uses the non-MAME PCB type `finalgrom99`. Its sockets hold the cartridge's own TI programs: `rom_socket` is the image browser, `grom_socket` the GROM 3 wrapper, and `help_socket` the help viewer. They're GPL v3, assembled from the FinalGROM's `ti/` sources by `tools/make-finalgrom99-rpk.sh`.
  - The modules folder chosen in Settings plays the SD card. The usual one is the repo's `FinalGROM99/` folder, which is git-ignored: cartridge images must never be committed (they were expunged from the history).
  - The real TI-side code runs unchanged. In menu mode the board builds the browser at >6000 and its 32-byte entries at >6A00, following `genMenu`.
  - The TI sends a selection as 12 bytes: a ROM write that moves into >7000 clocks one byte, `(offset >> 1) & >FF`. The board then loads the image (or changes folder, or loads the help viewer) inside that write. The time this takes is returned through `takeWaitCycles()` and added to the instruction's cycles, so the CPU's absolute schedule doesn't race.
  - The SRAM is 1 MB. GROM n lives at >F0000 + n × >2000. Banks switch on any ROM write: `(A7–A1) & mask`. RAM mode puts RAM at >7000 with its own bank, switched at >68xx; GRAM mode makes the loaded GROMs writable (`MemoryBus` passes GROM data writes to the module, at the address register less one).
  - Running programs can reload or dump images: `>99 OKFG99 >99`, then 12 bytes. Dump overwrites the files without changing their length, which is why the app's entitlement is user-selected **read-write**.
  - The card's file names are FAT 8.3 short names: names that fit become upper case, and longer ones become `PREFIX~N` (as reload programs expect). The `C`/`D`/`G` suffix rules apply to the short name.
  - Folder and autostart entries show the Mac's name, upper-cased for the browser's >20–>5F font.
  - Reset Console keeps the loaded image, as on hardware: the TI menu then shows that image's own entries. Reset FinalGROM99 runs `resetCartridge()` inside a full system reset, back to the browser.
  - The last image loaded is saved in UserDefaults: its folders and file by Mac name (`FinalGROM99LastSelectionFolders`, `FinalGROM99LastSelectionFile`) and the 12-byte selection (`FinalGROM99LastSelection`). On restore the file's current short name replaces the saved one, since `~N` names can shift as files are added. When the cartridge is restored at launch, `restoresLastSelection` makes the power-on reset reload that image; if it's gone, the browser starts. Every other `resetCartridge()` (Open Cartridge…, Reset FinalGROM99, a new folder) clears it.
- **Disk controller:** Settings > Disks picks None, the TI Disk Controller or the Myarc HFDC (`DiskController` in `SettingsModel.swift`, saved as `DiskController`; first read from the old `HFDCEnabled` toggle, so the default is the HFDC). A new choice asks first (`SettingsModel.confirmDiskControllerChange`, Reset/Cancel); the picker's binding runs the alert after the click, and Cancel leaves the choice as it was. Both answer CRU >1100, so `MemoryBus.selectDiskController` puts one in `dsrMemory[0x0880]`, inside a system reset's `prepare`. With the TI card, the Disks menu, the Disk Explorer, the menu bar lights and their menu, and the open-from-Finder prompt show only DSK1–3 and no WDS drives (`DiskController.shownFloppyCount`/`showsHardDisks`; the Disk Explorer moves its selection to DSK1 if its drive went away).
- **TI Disk Controller** (PHP1240, `TIDiskController`): an FD1771 (`FD1771.swift`, MAME's `wd_fdc_device_base` for the FD1771's configuration only: FM, inverted data bus, head load, extended DDAM, no motor or side control) at >5FF0–>5FF6 (read) and >5FF8–>5FFE (write), drives DSK1–3.
  - It has no drives of its own: it uses the HFDC's `floppies`, `scheduler` and `driveActivity` (`MyarcHFDC.noteFloppyActivity`), so the Disks menu, Disk Explorer, menu bar lights and image write-back work unchanged. `FD1771.setFloppy` takes the drive's `indexPulseCallback`; switching cards resets both, which lets go of it.
  - CRU: a 74LS259 latch (0 card select, 1 motor trigger, 2 wait states, 3 HLT, 4–6 drive selects, 7 side). Bit 1's rising edge triggers the 74123 motor monoflop (0.33 × 200 kΩ × 47 µF ≈ 3.1 s, retriggered no sooner than 10 ms), which turns the drives' motors on and forces READY.
  - **Wait states.** With bit 2 set, an access to the chip holds the CPU while there's no DRQ or INTRQ and the motor runs (MAME's `operate_ready_line`); the DSR reads sector data this way. `waitWhileNotReady` runs the scheduler forward in 4-cycle steps until it clears; the cycles go to the instruction through `DSRMemoryPool.takeWaitCycles()` (MemoryBus adds them after DSR reads and writes) and are skipped by the next `advance(cycles:)`, so emulated time isn't counted twice.
  - Software that drives the chip itself works: Miller's Graphics Explorer (`DSK1.EXP` from Editor/Assembler option 3, a copy-protected HFE with a bad-CRC sector on track 2 and 1024-byte sectors with fake IDs on tracks 20–39) loads and runs. So do MG's Advanced Diagnostics and DISkASSEMBLER (Extended BASIC autoloads `DSK1.LOAD` on each), whose readme says DISkASSEMBLER didn't work in MAME in 2018.
  - **Unreadable disks.** The FD1771 reads FM only and the DSR steps 40 tracks, so MFM (double or high density) and 80-track disks load but the TI can't read them. `TIFDCCompatibility` (`HFDC/`) decodes the first formatted track at each cell size and keeps the one with the most good-CRC IDs (MFM read as FM shows a few stray marks), and counts the tracks holding data. With this card selected, inserting such a disk asks first (Insert Anyway/Cancel; not when restoring at launch), switching to it lists DSK1–3's unreadable disks in the reset confirmation (both alerts put the warning in `DiskDrivesModel.warningAccessory`, darker orange (`warningColor`, systemOrange in dark mode) beside the warning triangle, 420 pt wide, which widens the alert), and the Disk Explorer shows an orange warning under the drive name. Checked: arktest.dsk, RASTAN.dsk and mdm5.dsk are flagged; the SD V9T9, PC99 and HFE disks in `disks/` aren't. No 80-track image was tried.
  - Tested: Disk Manager 2's Initialize New Disk (write track) on a blank V9T9 image, and TI BASIC program and DIS/VAR 80 file writes, checked on the written-back image. Not tested: HFE write-back through this card.
- **HFDC (Myarc Hard and Floppy Disk Controller):** CRU >1100 (bit address `0x0880`), DSR ROM `hfdc_dsr.u34` from `ti99_hfdc.zip` (16 KB, four 4 KB pages). The default disk controller; changing it in Settings resets the console.
  - Four floppy drives (DSK1–4) and three MFM hard disks (WDS1–3), inserted from the **Disks** menu and restored at launch through read-write bookmarks (`HFDCFloppyBookmarkN`, `HFDCHardDiskBookmarkN`). `DiskDrivesModel` owns the files; disk swaps are hot (no reset), applied on the CPU thread through `TMS9900CPU.performAtInstructionBoundary`.
  - It's a bit-level port: the HDC9234 reads and writes flux (floppies, `FloppyDrive.swift`, from MAME `floppy.cpp`) and encoded track words (hard disks, `MFMHardDisk.swift`, from `mfmhd.cpp`/`mfm_hd.cpp`). MAME's structure and state names are kept so they can be compared.
  - **Emulated time.** `EmulatedScheduler` replaces attotime/emu_timer: Double nanoseconds, advanced by `MemoryBus.advancePeripherals(cycles:)` after every instruction and idle step (cycles × 333). Keep HD times whole nanoseconds: `MFMHardDisk` counts 100 ns cells by division, and fractional times once duplicated words and broke every data CRC.
  - **Floppy formats** (`DiskImageFormats.swift`): V9T9 sector dumps and PC99 track dumps (`TI99DiskFormats.swift`, from `ti99_dsk.cpp`) and HFE (`HFEFormat.swift`, from `hxchfe_dsk.cpp`). Deviations from MAME: HFE images are saved (MAME can't), resampled into the file's own layout; the sector-dump save handles 36-sector HD disks and doesn't loop forever on 16/18-sector mixes.
  - **Drive type follows the image** (no setting): 40-track images get a 5.25" DD drive, 80-track a 5.25" QD, high density a 3.5" HD. The DIP switches the DSR reads (CRU bits 0–7 with CSEL) follow the drive types.
  - Floppies stay in memory and are written back (snapshot, then a background queue) when the motor turns off (as MAME's commit_image), on eject, and at quit.
  - **CHD** (`CHDFile.swift`): uncompressed v3/v4/v5 only, read-write (MAME only writes v5); compressed or parent images are rejected with an alert. New Hard Disk Image… writes a blank v5 with GDDD geometry; GDDI layout metadata is written when the image is ejected or the app quits. Tracks are cached (20 lines) and written back every 5 s and on eviction.
  - A console reset resets the card, the HDC, and the floppy drives, and drops INT1 (the 9901 keeps latched lines); hard disks keep spinning, unlike MAME.
  - CRU reads and writes reach a card by its 128-bit window (`cruAddress & 0x0f80`) whether or not its ROM is selected.
  - The HFDC raises INTA (INT1) when each command completes; the console ISR then scans the cards (selecting and deselecting them), as in MAME.
  - The TIPI also answers DSK1–DSK4, and it's scanned first (>1000), so remove the TIPI's DSK mappings (or disable it) to use the HFDC's or the TI Disk Controller's floppies.
  - **Disk Explorer** (⌘8, `DiskExplorerView`/`DiskExplorerViewModel`, window 1300 pt wide): drive list, and tabs for the selected disk: Catalog, Sectors (a 256-byte sector editor), Track and Log. **Show in Finder** (also in each Disks menu drive submenu, `DiskDrivesModel.revealInFinder`) selects the drive's image file. **Export Disk…** saves a floppy as a V9T9 sector dump (`readFloppyDump`; unreadable sectors are zeros); hard disks aren't exported.
    - **Sectors:** the shown sector is decoded as what the catalog's `TIDiskMap` (`TIDiskCatalog.map`, sector → `TISectorRole`) says it holds, by `TISectorDecoder` (`HFDC/`): floppy VIB (bitmap in 64-sector groups), FDIR, FDR (flags, counts, clusters), HFDC VIB/root, DDR (>0D "DIR", parent >1A, subdirectories >1C), FDIR (AUs), allocation map sectors 1–31, FDRs (FI, previous/next >1E/>20, FDIR >24, AU pairs) and file data: FIX and VAR records (>FF ends a sector; the EOF offset bounds the last), DIS as text, INT as items (radix-100 numbers, strings), each with its hex and ASCII; PROGRAM sectors as image offsets, with an E/A or BASIC header in the first. Gaps are Unused/Reserved fields; free sectors come from the allocation map. HFDC dates are hhhhhmmm mmmsssss / yyyyyyym mmmddddd (years < 50 are 20xx). A details pane lists the fields; bytes are tinted by field kind, and hovering or clicking a byte or a field highlights the other. Pointer fields link to their sector (→ N), with Back. Decoding reruns on every byte change: loads, followed drive transfers, edits and catalog rereads. While paused, clicking a row turns that row into a hex text field (Return or leaving it applies, Escape cancels).
    - **Catalog:** a table of files with each one's FDR sector and data sectors (`TIDiskFile.fdrSector`/`fdr`/`dataSectors`). Floppy chains are 3-byte clusters from >1C; HFDC hard disk FDRs have "FI" at >1C and start/end AU pairs from >28 (checked on `geneve.chd`: AUTOEXEC at 54016, files' chains match their sizes); a file over 54 clusters continues in further FDRs (`TIDiskFile.continuationFDRs`): >20 is the next FDR's AU, and the HFDC DSR puts it in the next free sector of the same AU when it can, so every sector of that AU is tried for one with "FI", the same name and FDIR (>24), and >1E naming the previous FDR's AU. A continuation's >0E is the file AU its clusters start at, and its >22 counts its own AUs. Checked on `disks/fragtest.chd` (a copy of `geneve.chd` with FRAGA and FRAGB, DIS/FIX 128, 400 records each, written alternately from Extended BASIC so their AUs interleave): FRAGA's FDR at 2608 (AU 1304, >20 = 1304) has 54 AUs, its continuation at 2609 has 46. A chain that still falls short shows orange. Double-click (or **View Contents**) opens a sheet with the whole file decoded by `TIFileDecoder` (`HFDC/`), with Copy and Save as Text…: DIS records as text lines; INT records as items (8-byte radix-100 numbers, shown TI-style like 1E+100; an all-printable 8-byte item is taken as a string, since "TI-99/4A" also parses as a number); PROGRAM images as a TI BASIC / Extended BASIC listing (8-byte header: check word = line table end XOR start, or its negation when XB-protected; line table entries of line number and pointer to the line's first token, after its length byte; tokens from >81, >C7 quoted and >C8 unquoted strings, >C9 line numbers; "Extended BASIC" when XB-only tokens appear), Extended BASIC's INT/VAR 254 long format (first record >ABCD; records read one per sector by position, so a damaged sector, one whose length byte isn't >FE, loses only its own lines, which are marked with the sector; checked on `disks/CHI0003.DSK`'s KIDNAPPED, a PC99 image with 12 sectors filled with >5B, two of them in that file; and on `disks/ChicagoTILibrary/CHI0227A.DSK`, whose *FA--INPUT, *FA-CHANGE and *FA-REPORT list 279, 350 and 314 lines cleanly), Editor/Assembler option 5 memory images (flag >FFFF/>0000, length including the 6-byte header, load address; the length must fit the file's last sector and the load be >2000 or above, which rejects data such as RASTAN's RASTADH) as an address dump, following the chain of files whose last character is one higher, and saying whether the file continues an earlier one; option 3 tagged object files (DIS/FIX, uncompressed starting `0` + 4 hex digits, or compressed starting >01 with 2-byte binary values; `TIObjectDecoder`) as each record's tags (program ID, entries, REF/DEF/symbols, load addresses, data words with R for relocated ones, checksums verified for tag 7, which compressed files omit, sequence numbers), then the DEF/REF tables (each REF's chain of uses) and a dump of the memory loaded (relocatable code from R>0000, modules placed one after another); GIF images in DIS/FIX records (`TIGIFDecoder`: the records joined start with GIF87a/GIF89a and are the GIF's bytes, padded to the last record) drawn through `NSImage` above their header and blocks (screen, color tables, each image, extensions and comments, trailer, padding), with Save as GIF… (the bytes up to the trailer); Barry Boone's Archiver archives (`TIArchive`, from TIImageTool's `Archive.java`/`LZW.java`, found by content in any FIX file whatever its name: compressed ones are usually INT/FIX 128 and start with the 9-bit clear code) as a table of their files: the directory is whole sectors of 18-byte entries (name, flags, records per sector, sectors big-endian, EOF offset, record length, level 3 records little-endian), the last ending in "END!" at >FC, and each file's sectors follow in order; compressed archives are LZW, 9–12 bits MSB first, 256 clear, 257 end, a width increase cancelled by an end code at the old width. Each archived file gets an FDR made from its entry, so View Contents (double-click, or the button) decodes it like a catalog file, E/A 5 chains among the archive's files included, with Back to the archive, and Export as TIFILES… saves it; an archive that ends before its directory says notes it and pads with zeros; and anything else as a dump. No disassembly. The catalog's **Contents** column names each file's kind (`TIFileDecoder.identify`: TI BASIC, Extended BASIC, E/A 5 at >xxxx (", more" when another file follows), E/A 3 object, E/A 3 compressed object, GIF image W×H, Archive or Archive, compressed), read when the catalog is: one data sector per file, the whole file for BASIC programs. Checked on `Editor_Assembler_Part_A.dsk` (ASSM1→ASSM2, EDIT1, BSCSUP with all checksums OK, DEBUG compressed), Part B, `mdm5.dsk`, `TIARTIST.DSK`, `RASTAN.dsk` and `hithike.dsk`. GIFs: the 78 DIS/FIX 128 GIF87a files in `geneve.chd`'s `gif` and `TMP` directories all parse to one image with a trailer, and ImageIO reads them. Archives: of 93 sample .ARK files in TIFILES format, 92 unpack completely (164ARK's own data ends 1390 bytes short of its directory); `disks/arktest.dsk` (git-ignored, DSDD) holds ARC40ARK, VIRUS@, TIPI2ARC and 164ARK, and VIRUS@'s HELP opens as an Extended BASIC listing. Tested: `fd1771test.dsk` HELLO and DATA, the Explorer disk's BASAMPLE and protected XBSAMPLE, DSK1.LOAD, and an INT/VAR 80 file written from TI BASIC (`WDS3.INTTEST` on `fragtest.chd`). No disassembly: the CPU's instruction decoder reads live CPU memory. Show First Data Sector stays in the buttons and context menu; **Export as TIFILES…** writes a 128-byte header from the FDR (level 3 records copied as stored) and the data sectors (`TIDiskCatalog.tifiles`).
    - **Track:** a physical cylinder and head decoded as recorded by `FloppyTrackDecoder` (`HFDC/`, so in both targets): every ID field (byte offset from the index, C/H/S, size, ID CRC), its data field (mark >FB/>F8/>F9/>FA, all its bytes, data CRC), duplicate IDs and data marks without an ID; IDs that don't match the track, odd sizes, other marks and bad CRCs are flagged. Floppies try the disk's cell size, then FM/MFM/HD. Hard disks use `MFMHardDisk.inspectTrack` (the cached track if there is one, else one built from the CHD, without touching the cache), whose words are turned back into cells: one >A1 before each mark, FE/FF/FC/FD ID marks carrying cylinder bits, size (N + 1) × 128. A timeline strip shows the fields between index pulses (click to select). **Raw Track** shows the bytes as Read Track returns them, realigned at each mark (marks in orange). "Follow head" tracks the drive's head and selects (▶) the field of the controller's last ID. The logical reader (`getSectors`) ignores CRCs and sizes other than 256. On the Explorer disk, track 20 shows two 1024-byte sectors with fake IDs (cylinder 240, sectors 224–225). On a single-sided disk, side 1's noise decodes as stray marks with bad ID CRCs.
    - **Log:** `DiskCommandLog.shared` (`HFDC/`, a locked ring of 2000 entries, kept whether or not the window is open): each FD1771 and HDC9234 command as it starts, with the registers it uses, and its status when it ends, decoded (errors in red), with emulated time and drive. Set Register Pointer isn't logged. The HDC9234's chip status is only explained when a command failed (successful reads leave >20 set). The HFDC entry's drive comes from the HDC's drive type and the drive the board connected. Tested with both cards during Extended BASIC's autoload from DSK1.
    - Each drive has R (green) and W (red) lights, bright for 250 ms of emulated time after a DMA byte and dim while a disk is inserted, and shows its head position (track, head) and the sector ID of its last read or write. A DMA write to buffer RAM is a disk read; a DMA read is a disk write.
    - `MyarcHFDC.noteActivity` records this per drive in `driveActivity`, fixed storage (floppies 0–3, hard disks 4–6) written on the CPU thread and read by the main thread without a lock. With each transfer it saves the HDC's current ID registers (`HDC9234.currentID`: cylinder, head, sector).
    - The sector editor follows the selected drive's reads and writes: the ID field maps back to a logical sector (`FloppySectorLayout.logicalSector`, or the CHD geometry for hard disks). A written sector is read again once the drive is quiet. Unsaved edits stop the following.
    - The catalog is read when a disk is loaded, after a Disk Explorer sector write, and once the drive has been quiet for 250 ms after the emulated system writes to it. Sectors are read through the CPU lock one track at a time (`readFloppyTrack`) or one sector at a time (hard disks), so the CPU is held up only briefly. Sector access is in `HFDCSectorAccess.swift`, called under `TMS9900CPU.synchronized`. Floppy sectors are decoded from the flux track, and a write regenerates that whole track in MAME's standard layout and marks the image dirty. Hard disk sectors go to the CHD after flushing the track cache, and the cache is then reloaded. Edits are applied only while the CPU is paused.
  - **Menu bar lights.** A status item (`DiskMenuLights` in `DiskCommands.swift`) shows four floppy and three hard drive icons: dimmed with no disk, plain when idle, red while writing, green while reading (250 ms of emulated time, as in the Disk Explorer). `AppModel.refreshAllModels` calls `refresh()` every tick; the image is redrawn only when a drive's state changes, in solid white or black for the menu bar's appearance. Its menu (rebuilt on open) lists each drive's disk with Insert…/Eject/Show in Finder, and Show Disk Explorer, which uses an `openWindow` closure set in the emulator window's `onAppear`.
    - Not in the Disks menu title: the menu bar ignores image attachments in an attributed title, and draws a top-level item's `image` in gray (no red/green, dimmer than other titles).
    - `refreshAllModels` also runs during `TI994AApp.init()` (a restored cartridge resets the system), before `NSApp` exists, so the refresh checks for it.
    - **TIPI light.** A second status item (`TIPIMenuLight`, same file) shows an up arrow (TI sends a message byte) and a down arrow (TI takes a byte from the Pi): red and green for 250 ms, plain while the WebSocket is connected, dimmed while it isn't, hidden while the TIPI is off. `TIPIDSR.lastSendTime`/`lastReceiveTime` are real-time uptime nanoseconds (the HFDC's scheduler doesn't run with that card off), written on the CPU thread and read without a lock. Its menu shows the connection state and address, and Open TIPI Web Page (`SettingsModel.tipiWebPageURL`, port 9900, as the Settings button).
  - **Quick Look** (`TIFilePreview` extension, formerly `TIDiskPreview`, embedded in the app): a data-based HTML preview with the disk's catalog. The app declares imported UTIs `com.webdeck.ti994a.floppy-image` (dsk/tdf/dtk), `.hfe-image` and `.chd-image`, which the extension lists in `QLSupportedContentTypes`. It also previews `.rpk` cartridges (`com.webdeck.ti994a.rpk-cartridge`): `meta-inf.xml` name/year/distributor, board type, sockets with sizes and the programs, DSRs and subprograms in each GROM/ROM header, RAM, and the archive's files. `Utilities/ZipArchive.swift` and `Utilities/RPKCatalog.swift` are members of both targets (listed explicitly in the project). Open Cartridge… shows the same description in a `DiskCatalogPanelPreview` accessory, which takes a describe closure and shares the disk choosers' preview-folder bookmarks. `TIDiskCatalog.swift` reads floppy and HFDC hard disk file systems (hard disk layout from TIImageTool). The extension compiles the `HFDC/` folder except `HDC9234`, `MFMHardDisk`, `MM58274C` and `MyarcHFDC` (an exception set in the synchronized group), so app-only code that uses the card goes outside that folder.
  - **Opened from outside:** floppy, HFE and CHD images are an Editor document type, so Finder and `open -a TI994A disk.dsk` reach the same delegate method, which sends disk images (by extension) to `DiskDrivesModel.openDiskImageURL`. An alert lists what each drive holds and offers Insert in DSK1–4 (or WDS1–3 for CHD) or Don't Insert; Return picks nothing (an alert puts its Return button first, which would reorder the drives) and Escape is Don't Insert. With no disk controller it says to choose one, and a CHD with the TI Disk Controller says hard disks need the HFDC. The bookmark is saved as for the choosers.
  - The Insert Disk…/Insert Hard Disk… choosers show the catalog in a disclosed accessory (`DiskCatalogPanelPreview`, kept 130 pt tall so the file list stays usable; the list takes the button row when the Allow button is hidden). The sandbox only allows reading a file before it's chosen if the app already has access, so when a read fails the pane offers "Allow Previews in This Folder…". That stores a read-only folder bookmark (`DiskPreviewFolderBookmarks`, resolved once per session). Quick Look inside the panel is blocked for the same reason.
  - Use the `TI994A` scheme. Running the extension target opens Xcode's "Choose an app to run" dialog, which hung Xcode; that scheme's autocreation is suppressed.
  - Licenses: `ti99_dsk.cpp`, `ti_fdc.cpp` and `mfmhd.cpp`/`mfm_hd.cpp` are LGPL-2.1+; the other ported files are BSD-3-Clause. pico9918-core is MIT.
- **Console model:** Settings > Emulator > Console: TI-99/4A (default), TI-99/4QI or TI-99/4 (`ConsoleModel` in `Emulator/ConsoleModel.swift`, saved as `ConsoleModel`). Changing it resets the console; `Console.select` runs as the reset's `prepare`, reloading the console ROM/GROMs (`ConsoleModel.consoleROMs`/`groms`) and fitting the VDP. `Console.current` is read without a lock on the CPU and main threads.
  - A saved model whose ROM sets are missing falls back to the 4A (`Console.effectiveSaved`), at launch and in `MemoryBus.loadBIOS()` after a folder change.
  - **4QI:** its GROM 0 drops the search for ROM-only cartridges (they're left out of the menu). CRU accesses don't reach the cartridge (`routesCRUToCartridge`), as in MAME's `cruread`/`cruwrite`.
  - **99/4:** only the TMS9918 (`requiredVDP`); Settings > Video shows it instead of the picker and keeps the saved choice for the other consoles.
    - 40-key keyboard (`keyMatrixMap994`, from MAME `INPUT_PORTS_START(ti99_4)`, checked against GROM 0's key tables at >1786/>17F6): columns 0–4, SHIFT at row 4 column 0, no FCTN, CTRL or Alpha Lock; SHIFT gives the symbols and the arrows (SHIFT-E/S/D/X). Mac symbol keys map to SHIFT combos; a combo presses SHIFT first and the key 40 ms later (`setFortyKeyCombo`), since pressing both at once sometimes gave the plain key.
    - The 9901 ignores the Alpha Lock bit (21). Columns 5 and 6 are joysticks 1 and 2 (the console ROM's KSCAN at >0278 adds 5 to the joystick number), read from the matrix's joystick columns 6 and 7, so the keyboard joystick keys and game controllers are unchanged.
    - No IR handset (a prototype): INT12/P10 (CRU bits 12 and 26) reads the line level, high, and P1 (bit 17) reads 1, as MAME's twin joysticks give. The level-1 ISR at >0A4C tests bit 26 and otherwise runs the handset handshake, which waits on P1 forever. The 4A mapping sends bit 26 to bit 18, so this is checked before the remap.
- **VDP:** chosen in Settings > Video (`VDPType`, saved as `VDPType`, default TMS9918A from pico9918-core). Changing it resets the console.
  - Everything else uses `VDP.current` (`VideoDisplayProcessor` protocol). `VDP.select` runs as a `resetSystem` preparation on the CPU thread: the old VDP is `detach()`ed (render loop stopped, INT2 released), `MemoryBus.vdp` is replaced, and the new render loop starts if the CPU is running.
  - **pico9918-core** (visrealm, MIT) is the submodule `Packages/PICO9918Core/pico9918-core`, pinned to a commit (it has no releases). After cloning: `git submodule update --init`. The local Swift package `Packages/PICO9918Core` compiles its C sources (the portable TMS9900 GPU core, not the Pico's Thumb one). `include/` holds the module map, the umbrella header, symlinks to the core's headers, and the generated `pico9918_build_config.h`; `generated/overlay` holds the splash/font arrays. `tools/update-pico9918-core.sh` (cmake + python3) regenerates both after the submodule moves; keep the defines in `Package.swift` matching its output.
  - `PICO9918VDP` wraps one `pico9918_t`. The core forbids concurrent calls, so every call holds an `OSAllocatedUnfairLock`: the CPU thread for one port access, the render thread for one scanline.
  - It renders the core's full frame (`pico9918_frame_scanline`): 240 virtual lines of 552 pixels (512 picture plus 20 border each side, so a TI pixel is two), paced on the 262-line grid. The frame interrupt fires at the core's trigger line (216 with 192 rows), 70 lines before the next frame's first picture line, as on a TMS9918A; `pico9918_frame_end` returns the next frame's geometry. INT2 follows `pico9918_interrupt_status` (which includes the F18A's line interrupt).
  - Pixels are BGR12, converted through a table into little-endian XRGB, the layout Core Animation draws without converting. A frame whose pixels are all doubled (everything but 80 columns) is published 276 wide, which halves the UI's cost.
  - The PICO9918 and PRO need their 256-byte config block (defaults, never zeros: the palette is in it); it's saved in `Application Support/PICO9918/` when the guest asks. Both show their badge in the border at power-on, as the board does. The F18A-class chips run their GPU at the core's own clock (`pico9918_gpu_set_clock`).
  - The VDP Explorer reads registers, status and address through the core's debug API, and a 16K VRAM copy refreshed after every frame. Mode and table addresses come from `VDPRegisterTables` (shared with the built-in VDP's renderer). The status register is read-only in the explorer for every VDP.
  - While an F18A-class chip (F18A, PICO9918, PRO) is unlocked, the VDP Explorer grows to 1250 pt and shows an F18A panel from `VideoDisplayProcessor.f18aState` (nil otherwise): the GPU (running, PC, WP, ST, R0–R15), VR0–VR63 (editable while paused, through `setRegister`), the enhanced registers decoded, SR0–SR15 and the 64-entry palette. Status is read with `pico9918_status_value`, which clears nothing. The core's palette words carry an alpha nibble above the 12 RGB bits, masked off.
- **Reference:** MAME is the behavior reference. Before treating odd game behavior as an emulator bug, compare against MAME. For example, in Parsec FCTN-= does nothing until the ship crashes; MAME does the same.

## Build and run

- The `TI994A` scheme builds **Release**. Swift 5 language mode, default isolation is nonisolated, strict concurrency is minimal, deployment target macOS 14.6.
- The app is **sandboxed** (`com.webdeck.TI994A`, `TI994A.entitlements`).
- The project file lists files explicitly. Add new source or resource files through Xcode (or XcodeWrite) so they join the target. Copying a file into the folder is not enough.
- There are no tests.

## Threads and timing (do not break)

- **CPU thread.** Runs on its own thread with a busy-wait (`Timing.delayUntil`). It keeps an **absolute schedule**: each instruction's `cycles` × 333 ns advances `instructionDispatchTime`.
  - If you need to stall the CPU (for example, a hardware READY wait), add the wait to `instruction.cycles`. Spinning in real time without doing that puts the CPU behind schedule and it races to catch up.
- **Pause then resume.** `resume()` while a pause is still stopping the run thread (it clears `isRunning` on the main queue as it exits) is remembered in `resumeAfterStop` and run from that exit block. Before, it did nothing, so the CPU stayed stopped while the UI showed it running, and with refresh stopped the Disk Explorer showed empty drives.
- **VDP render thread.** Started and stopped by the CPU's `resume()`/`pause()`. It renders frames on a fixed 60 Hz grid and spins per scanline with `Timing.spinUntil` (`VDPRenderClock` for pico9918-core; the built-in VDP has its own copy of the loop).
  - The CPU must keep executing instructions while scanlines render. Software polls VDP status mid-frame and changes VDP state on the fly.
  - Never put rendering, or any scanline wait, back on the CPU thread. That broke CPU/VDP timing, flooded the Slow Opcode stats, and distorted audio.
- **Finished frames.** The VDP publishes each one as a `CGImage` snapshot under `frameLock` (`latestFrame(ifNewerThan:)`). The UI never reads the live bitmap.
  - The render thread is stopped while paused, so anything that changes the screen while paused must publish a frame itself. `step()` does this through `stepFrame()`, and `reset()` publishes a frame.
- **Busy-waits are intentional.** Instructions need sub-microsecond timing. Sleep-based waits wake tens of microseconds late.
- **Audio:**
  - `TMS9919Sound` synthesizes from live register state inside its SDL callback, so bursty CPU timing turns into audible distortion.
  - Speech has its own SDL device: 8 kHz, 64-sample buffers, synthesized in its callback, so the FIFO and status bits drain in real time.
  - Both use `TMS9919Sound`'s master volume. Speech is mixed at a gain of 0.5. MAME mixes speech at 0.50 against the sound chip at 0.75, so speech is meant to be the louder of the two.

## Interrupts and timer

These match MAME (`tms9901.cpp`, `ti99_4x.cpp`, `tms9928a.cpp`).
- **Interrupts are levels, not one-shot events.**
  - The VDP drives INT2 as `F bit && register 1 IE bit`. It re-checks the line at vblank, on status reads, on register 1 IE changes and on reset, and calls `TMS9901CRU.setInterruptLine` only when the line changes.
  - The 9901 latches INT1–15 and holds INTREQ while any unmasked line is asserted. It calls `TMS9900CPU.setInterruptRequest` only when INTREQ changes.
  - The CPU takes the interrupt at every instruction boundary while INTREQ is held and the ST mask is ≥ 1. The TI hardwires level 1, so the vector is always >0004. Taking it doesn't clear the request; the device must release the line (for example, the ISR reading VDP status).
  - Interrupt state in the 9901 is guarded by `interruptLock`, because the VDP thread sets lines.
  - Reading CRU bits 1 and 2 in interrupt mode returns the line state (active low).
- **Timer.**
  - A 14-bit decrementer counts down once every 64 CPU cycles. It's driven by `cru.advanceTimer(cycles:)` after each instruction, so it runs in emulated time, turbo mode included.
  - It always runs, wrapping from >3FFF. When it reaches 0 it reloads from the clock register, and raises the timer interrupt if the register is nonzero.
  - While the clock register is nonzero, the timer replaces INT3 for interrupts. CRU bit 3 still reads the keyboard.
  - Any write to mask bit 3 clears a pending timer interrupt.
- **Clock mode (bit 0 = 1).**
  - Bits 1–14 write the clock register (each write reloads the decrementer) and read the value latched on entering clock mode.
  - Bit 15 reads INTREQ* (active low). Writing 0 to it is the soft reset (RST2*): masks cleared, pins 16–31 back to power-on values, clock untouched.
  - These bits are handled before the mirrored-bit remap (11→27, 13→25, 14→24, 15→23), which applies only to interrupt mode.
  - Bits 16–31 stay accessible and don't change the mode.
- **IDLE.** The CPU keeps clocking, as in MAME, instead of blocking its thread.
  - The run loop calls `executeIdleStep()`, which spends 8 cycles on the absolute schedule and clocks the 9901 timer.
  - IDLE ends only when a reset, a LOAD, or an interrupt the ST mask allows is taken. A masked interrupt doesn't end it.
  - Pausing keeps the idle state. `step()` leaves it.
- **Known differences from MAME.**
  - A 9901 reset keeps the latched line states.
- **Reset.** The Reset button, Reset Console (⌘R) and inserting a cartridge all do a full system reset (`TMS9900CPU.resetSystem(prepare:)`), as the RESET line does on hardware and as MAME does: CPU, 9901, VDP, sound, speech and SAMS.
  - While running, the reset is applied on the CPU thread at the next instruction boundary. A module swap is passed as `prepare` and runs inside that same reset, so the CPU never executes the new cartridge from the old program's state.
  - Pending preparations are chained, so a quick Reset after loading a module doesn't drop the swap.

## Pasting text

- **Edit > Paste to TI Keyboard** (⇧⌘V; ⌘V while the emulator window is key, caught in its key monitor) types the clipboard through `TextPaster` (`Emulator/TextPaster.swift`). While pasting, the item becomes Stop Pasting (⌘.).
- Each character becomes a Mac key (US layout) plus Shift, sent through `KeyboardMatrix.setKeyPressed`, so it follows the same maps as typing: FCTN symbols come from the shift maps, and other shifted characters press TI SHIFT 30 ms before the key. Characters with no TI key are skipped; CR, LF and CR LF are Enter; tab is a space.
- Real-time pacing: 60 ms held (100 ms for the 99/4's delayed SHIFT combos), 60 ms released, 400 ms after Enter. Case is kept (Alpha Lock still applies); on the 99/4, letters are typed unshifted, since SHIFT makes them symbols there.
- Tested in TI BASIC on the 4A with every printable ASCII character.
- **Keyboard text input** (`Views/KeyboardTextInputView.swift`): a transparent accessibility text area over the emulator screen (the screen itself is `accessibilityHidden`, so hit tests find it). It takes no mouse or key events. Text written to its value or selected text goes to `TextPaster.typeText`, which queues after anything still typing. Its value is a transcript of what it has typed (last 4096 characters), so writers can read it back; a value that starts with the transcript types only what follows.
- `typeText` (not clipboard paste) understands an escape notation, case-insensitive: `{FCTN+X}`, `{CTRL+M}`, `{SHIFT+E}`, `{CTRL+FCTN+1}` (modifiers down first, then one key: a letter, digit, unshifted symbol, ENTER or SPACE; no FCTN or CTRL on the 99/4), `{ENTER}`, `{SPACE}`, `{WAIT ms}` (up to 60000), `{ALPHA ON}`/`{ALPHA OFF}` (until the window next becomes key), and `{{` for `{`. Anything else in braces is typed literally.
- **Choosing a cartridge or disk in tests:** the Open panel can't be driven, so run `open -g -a <built TI994A.app> carts/<name>.rpk` (or `disks/<name>.dsk`, or several files; `-g` keeps it in the background). A cartridge at launch inserts at once; otherwise click OK, or the drive's button, in the alert with `app_click`.
- **Automated testing:** computer-use `app_type` into that AXTextArea types anything, in the background, with no hook. For example, `{WAIT 1500} {WAIT 1500}1{WAIT 3000}` reaches TI BASIC from power-on. When typing program lines, put `{WAIT 1000}` after each `{ENTER}`: TI BASIC drops keys while it stores a line, and longer programs came out garbled without it. Tested: SHIFT, FCTN-3, FCTN-= (QUIT), `{{`, ALPHA ON, WAIT. The computer-use tools refuse menu items that read the clipboard, so they can't use Paste to TI Keyboard.

## Key event pacing

- Mac key events go through `KeyboardMatrix.applyKeyEvent`, which stretches taps too short for KSCAN: a key is held at least 60 ms, a later press waits until a stretched key has been up 30 ms, and a modifier's release waits 10 ms past the last key released under it. Bursts of events (synthetic ones send key-down and key-up together) are typed one key at a time, in order. Ordinary typing is never delayed. `releaseAllKeys()` cancels anything scheduled.
- Background key events from the computer-use `app_key` tool reach the emulator window this way: letters (always unshifted), digits, space, Return, and the arrows/Escape/Tab (joystick 1). The tool won't send punctuation or Shift in the background; for those, use `app_type` into the keyboard text input (see **Pasting text**).

## Joysticks

- TI joysticks are read through the keyboard matrix: joystick 1 is column 6, joystick 2 is column 7, with rows 0–4 for fire, left, right, down and up.
- `KeyboardMatrix.isKeyPressed` ORs in `GameControllerJoysticks`, so the keyboard joystick keys still work. Those keys are the arrows, keypad 4/5/6/8, Escape and Tab.
- The first two connected controllers are joysticks 1 and 2. The d-pad and left thumbstick (≥ 0.5) steer, and any face button, shoulder or trigger fires.
- The handlers write on the main queue into fixed, never-reallocated storage that the CPU thread reads.
- No sandbox entitlements were needed for the controllers tested. If one isn't detected, try the App Sandbox USB/Bluetooth hardware options.
- Monitoring starts in `TI994AApp.init()`.

### Mechatronic mouse

- Settings > Emulator > Joystick Port: Joysticks (default) or Mechatronic Mouse (`MechatronicMouse.defaultsKey`, `JoystickPortMouse`). The mouse replaces both joysticks (keys and controllers); switching needs no reset. A system reset resets it.
- **Protocol.** Motion comes back on the left/right/down lines as a 3-bit step, (step - 1) & 7 (+3 to -4, 7 = none); bigger motions are split over several reads. Fire is button 1 (Mac left click), up is button 2 (right click), both active low.
- The 9901 calls `writePort` on every column-line change: 1 for stick 1, 2 for stick 2, 0 for any other column (MAME reports only joystick columns). Rows 0-4 of the joystick columns read `readPort()`, rows 5-7 read 1.
- **Deviation from MAME.** MAME samples on stick 1 -> 2 and swaps axes on stick 2 -> 1. That broke TI-Artist's `MECHA` driver (source in the TI-Artist package: `IN` selects >06, then >07, then STCRs bits 4-7, twice per call, then LDCR 0): TI-Artist calls KSCAN between calls, which leaves stick 2 selected, so every `IN` swapped the axes again and the pointer only moved diagonally. Now, as on the adapter, only a direct stick 1 -> 2 pulse acts: it latches the current axis's step and flips to the other axis; deselecting resets to X.
- **Capture** (`MouseCapture`, main thread): a click on the emulator screen hides the pointer and detaches it (`CGAssociateMouseAndMouseCursorPosition`), makes the emulator window key (the capturing click is swallowed, so it wouldn't be otherwise), and shows a subtitle. Escape in any window, or the window or app losing focus, releases it. Motion is the events' raw deltas at 0.5 counts per point (MAME's 50% sensitivity), accumulated under a lock and drained by the CPU thread.
- Tested with TI-Artist 2.01 and `DSK1.MECHA` (from Extended BASIC, TIPI DSK1), and with a test cartridge that runs the driver's read sequence.

## UI refresh design

- **Emulator window size.** View > Screen Size 1×/2×/4× (⌥⌘1/2/4) scales the screen and its border, 276×240 TI pixels (10 pixels each side, 24 lines above and below 192, so the F18A's 30 rows fit) (`EmulatorWindowScale` in `TI994AViewModel.swift`, saved as `EmulatorWindowScale`, default 2×). Scales whose window wouldn't fit the window's screen's visible area are disabled; if the saved scale doesn't fit, the largest that does is shown until it fits again. The screen is drawn with nearest-neighbor interpolation.
- **Refresh driver.** `AppModel` (`@MainActor`) drives all UI refresh from a `CADisplayLink` on the main run loop. The refresh is synchronous: no Tasks fan out per model.
  - The emulator window refreshes every tick.
  - Explorer windows refresh at 20 Hz (`explorerRefreshIntervalNanoseconds`), and only while their window is open.
- **View models** are `@MainActor @Observable final` classes conforming to the `RefreshableViewModel` protocol.
  - `AppModel` owns exactly one instance per window, created lazily and registered once. Views reference these as `AppModel.shared.xViewModel`.
  - Never create a view model in a view initializer. That leaked registrations in the past.
- **Only publish real changes.** `@Observable` notifies on every assignment, even when the value is the same. Always write through `update(\.keyPath, to:)` in `RefreshableViewModel.swift`, which assigns only when the value differs.
- **Keep refresh separate from user edits.** View models use an `isRefreshing` guard so refresh writes don't trigger the `didSet` handlers that forward edits to the emulator. Edits only take effect while the CPU is paused.
- **Keep layout cheap.**
  - Hex values use `HexField`, which shows read-only `Text` while the CPU runs and an editable `TextField` only when paused. Live-updating `TextField`s were the largest main-thread cost.
  - **Memory edits.** While paused, the Memory, GROM and VRAM views show each editable row's hex in a `TextField` (Return or leaving the field applies it; values that aren't hex, or bytes that can't be edited, stay as they were). A `MemoryEditor` per view says what's editable and writes straight into the memory, without the bus's side effects:
    - CPU: console ROM, scratchpad >8300->83FF, and the 32K expansion or SuperAMS RAM (`MemoryBus.canEditCPUByte`). Not DSR or cartridge space, the scratchpad mirrors, or the I/O ports. The SAMS Page view edits any physical byte.
    - GROM: the console GROMs >0000->5FFF. Not cartridge GROMs.
    - ROM and GROM edits patch the in-memory copy until the BIOS is next loaded.
    - VRAM: `VDP.current.pokeVRAM`. The screen isn't redrawn: a pico9918-core scanline also runs its GPU and changes status, so the edit shows on the next Step or Resume.
  - Split views so each part reads only the model properties it shows:
    - `VDPRow` in `TMS9918AView`;
    - `MemoryRowView` (`Equatable`) in `MemoryPoolView`;
    - `TMS9900ResetButtons` in `TMS9900View`.
  - Don't put alerts inside a view body that refreshes at 20 Hz. The old `Alert(...)` API rebuilds an alert that's already on screen, which left its buttons unresponsive. Use `.alert(_:isPresented:actions:message:)` in a subview that reads no changing state.
  - Explorer windows have fixed content sizes (`fixedWindowContentSize`).
- **Modal alerts and panels.** `runModal()` runs inside the action that opened it, so a second click (or an accessibility press, which doesn't return until the alert closes) could stack a second alert. Every command that opens one (Open Cartridge, Insert FinalGROM99, the reset confirmations, the disk choosers and New images, the BIOS folder) returns early while `NSApp.isShowingModal`. Nested modals inside one command (an alert after its panel, the launch BIOS chooser) are left alone.
- **Measured cost.** Main-thread idle during Parsec gameplay:
  - emulator window only: about 89%. After the window grew to 240 lines, at the title screen: about 81% with the built-in VDP and 79% with pico9918-core (its image includes the border);
  - with the VDP Explorer open: about 76%. The remaining cost is SwiftUI's per-update overhead.
  - Lowering that window's refresh rate is the next lever if it's ever needed.

## Speech synthesizer notes

- **Ports.** `MemoryBus` reads speech at >9000 and writes at >9400.
- **ROM bit order.**
  - The speech ROM shifts bits out LSB first, and the TMS5200 assembles them MSB first. So the CPU reads the ID byte >AA from a stored >55.
  - Dumps saved in CPU-visible bit order (first byte >AA) are bit-reversed on load.
  - If `ti99_speech.zip` isn't in the BIOS folder, or speech is disabled in Settings, the console sees no synthesizer.
- **Full FIFO.** A write to a full Speak External FIFO waits up to 50 ms. The wait is returned as CPU wait cycles.
- **Reset.** `TMS9900CPU.resetInternal()` resets speech. The console's start-up code also sends the speech Reset command (>70).

## Settings

`SettingsModel` and `SettingsView` cover, tab by tab:
- Emulator:
  - master volume, with a 1397 Hz preview beep (the TI startup beep) mixed into the sound chip output;
  - Memory Expansion, a radio group: None, 32k (the default) or 1MB SuperAMS. It's stored as two settings, `Memory32kEnabled` and `SAMSEnabled`; with the SuperAMS chosen, the 32k one stays on but is unused. The SuperAMS replaces the 32K expansion: `MainMemoryPool` routes >2000–>3FFF and >A000–>FFFF to it, so the Memory Explorer shows the mapped pages. While it's on, the Memory Explorer also shows the mapper (mode, and the page in each RAM block; click a page to open it) and a SAMS Page view of any physical page (`MemoryPoolViewModel.source`, `SAMSMemory.physicalByte`), and its window grows to 470 pt;
  - Joystick Port: Joysticks or Mechatronic Mouse;
  - Enable Speech Synthesizer, on by default;
  - CPU turbo mode;
- Video: the VDP;
- Disks: the disk controller, None, TI Disk Controller or Myarc HFDC (HFDC by default; resets the console);
- TIPI;
- FinalGROM99: the modules folder, stored as a security-scoped read-write bookmark (`FinalGROM99FolderBookmark`). Choosing a folder resets the FinalGROM 99 and the console. While another cartridge (or none) is inserted, the tab is disabled except for an Insert FinalGROM99 button; while it's inserted, a Reset FinalGROM99 button (same confirmation as the menu, `CartridgeModel.confirmReset`) is enabled when an image is running (`isFinalGROM99ImageLoaded`, updated by `refreshAllModels`);
- BIOS: the folder of MAME ROM set zips and what was found in each;
- Debugging: per-subsystem debug logging. Logs go to `~/Library/Logs`.

## Debugging the running app

These don't work:
- Device-interaction tools don't support macOS, and AppleScript and screencapture are blocked.
- The computer-use tools refuse menu items that read the clipboard (Paste to TI Keyboard), and `app_key` sends only some keys in the background. Type into the emulator with `app_type` on its keyboard text input instead (see **Pasting text**); hooks are rarely needed: cartridges open with `open -a` (see **Cartridges**).
- The scheme builds Release, so RunCodeSnippet fails and lldb Swift expressions can't see app types.
- The sandbox blocks `/tmp`, the app container, and `defaults write`, so external trigger files and preference keys don't work.

These do:
- A temporary, clearly marked hook in the emulator window's `onAppear` in `TI994AApp.swift`. It sets `KeyboardMatrix.shared.matrix[row][col]` directly and prints state, which you read with GetConsoleOutput. Remove the hook afterwards.
- Synthetic key events from such a hook. Build them with `NSEvent.keyEvent(with:...)` for the emulator window and queue them with `NSApp.postEvent(_:atStart:)`. The key handler takes press/release from the event type, and modifiers from `modifierFlags`. The emulator window must be key, and the app frontmost, for its key monitors to see them; `NSApp.activate(ignoringOtherApps:)` brings it forward.
- `sample <pid> 3` to profile threads. To measure main-thread idle, count the `__CFRunLoopServiceMachPort` samples.
- lldb Objective-C expressions with `@import AppKit;` on thread 1 for window and menu actions. Iterate over `[[NSApp windows] copy]`.
- Compile pure emulator logic standalone with `swiftc` plus stubs, in a scratch directory.

To check interrupt delivery, print the byte at >8379 once a second. The console ISR increments it once per VDP interrupt, so it should grow by 60 per second.

Parsec start sequence through the matrix: space (row 1, col 0), then "2" (row 4, col 1), then space at the Parsec title, then Q (row 6, col 5).

## History

| Commit | Change |
|---|---|
| `6c79fd9` | Observation-framework migration (starting point) |
| `d4e4bbe` | Synchronous display-link refresh; VDP render thread; frame snapshots; one view model per window |
| `c578ca7` | Fixed window sizes; read-only fields while running; Debug checkbox moved |
| `0f72677` | Speech synthesizer; volume slider; Reset alert fix |
| `8b5a73d` | VDP Explorer per-row observation; equatable memory rows |
| `bd578ee` | TMS9901 timer; level-triggered interrupts matching MAME |
| `3b3999b` | Game controller joysticks |
| `da111fd` | VDP reset publishes a frame (paused Reset showed a stale screen) |
| `6eed7cb` | CPU keeps clocking during IDLE; the timer runs and interrupts end IDLE |
| `83eb331` | Key state from key events (quick taps, right-hand modifiers, synthetic events); keys released on focus loss |
| `aff4ac4` | 1 MB SuperAMS with a Settings toggle; Memory Bus debug toggle fixed; 32K expansion defaults to on |
| `1daf52d` | .rpk cartridges via a file picker, all MAME PCB types (incl. cartridge RAM and CRU paging); full system reset on Reset and module load |
| `d0144ec` | FinalGROM 99 emulation via `FinalGROM99.rpk`; Module Picker replaced by Open Cartridge…; Reset Console / Reset FinalGROM99 menu commands; bundle moved to `FinalGROM99/` |
| `caa2e35` | Myarc HFDC: four floppy drives (V9T9/PC99/HFE) and three MFM hard disks (CHD); Disks menu; HFDC Settings toggle |
| `5bfbdb2` | Disk Explorer (sector editor, activity lights); TIDiskPreview Quick Look extension with TI catalogs |
| `b0640d7`, `c65c08a` | Disk catalog pane in the disk choosers; "Allow Previews in This Folder…" read bookmarks |
| `af05b01` | Menu reset confirmations; FinalGROM 99 restores its last image at launch; .rpk Quick Look preview and Open Cartridge preview pane |
| `bbcfea4` | System ROMs from MAME's zips in a chosen folder (incl. `ti99_complete.zip`); then ROMs and FinalGROM 99 cartridge images expunged from the history (hashes above are post-rewrite) |
| `ca5841e` | VDP chosen in Settings: pico9918-core's TMS9918, TMS9918A, F18A, PICO9918 and PICO9918 PRO, or the built-in TMS9918A; 276×240 screen; F18A panel in the VDP Explorer; memory edits while paused |
| `a7d30d2` | Console model setting: TI-99/4A, 4QI, 99/4 (40-key keyboard, TMS9918 only); FinalGROM99 Settings tab disabled without its cartridge |
| `00f64ef` | Module Explorer (⌘9): .rpk description, board state, ROM/GROM/RAM banks with headers, RAM editable while paused; FinalGROM99.rpk bundled with the app; Insert FinalGROM99 (⇧⌘O); Settings Insert/Reset FinalGROM99 buttons |
| `b66c2f7` | Paste to TI Keyboard (⇧⌘V); quick key taps held for KSCAN; accessibility keyboard text input with `{FCTN+X}`-style escapes, so tools can type in the background |
| `69e45d2` | .rpk opened from Finder or `open -a` (`onOpenURL`); no stacked confirmation dialogs (`NSApp.isShowingModal`) |
| `47cc57c` | Disk images opened from Finder or `open -a` (drive prompt); opened files handled by the app delegate, all of a multi-file open |
| `fabc5ca` | Mechatronic mouse on the joystick port (Settings > Emulator), with pointer capture; adapter flip-flop sampling so TI-Artist's MECHA driver works |
| `2ac7e06` | TI Disk Controller (FD1771) as a Settings > Disks choice instead of the HFDC, sharing its drives; DSK1-3 only in the Disks menu, Disk Explorer and lights; reset confirmation; Miller's Graphics Explorer loads |
| `00597aa` | CPU resumes when a resume arrives while a pause is still stopping it (the CPU stayed stopped while the UI showed it running; Disk Explorer showed empty drives); FD1771 format/writes, Advanced Diagnostics and DISkASSEMBLER tested |
| `06df816` | Disk Explorer tabs: Catalog (FDR and data sectors, TIFILES export), Track (decoded fields, timeline, raw track, floppies and hard disks), Log (FD1771/HDC9234 commands); Export Disk… as V9T9 |
| `adbe510` | Disk Explorer decodes the viewed sector (details pane, colored fields, links with Back); HFDC continuation FDRs; Catalog Contents column and View Contents: text, INT items, BASIC/XB listings, E/A 5 chains, E/A 3 object files, GIFs, Archiver archives |
| `989223b` | TI Disk Controller warns about MFM and 80-track disks (insert, controller switch, Disk Explorer); Show in Finder for disk images; Open TIPI Web Page in the TIPI light; free space percentage and archive compression ratio; damaged INT/VAR 254 sectors tolerated |

### Possible follow-ups

- Add support for RS232 card
- Add support for P-Code card
- Add support for GRAM Kracker
- Add support for SID Master 99
- Add support for FORTi card
- Add support for Grommy2 and TPphOS 9t9
- Add support for MBX
- Add support for PPEB
- Add support for the >1B00 DSR debugger built into the console ROM, like the PC99 Emulator (may require LOAD interrupt support)
- Add support to emulate the Geneve 9640 (TMS9995 + V9938) (with or without GenMod + 2MB MEMEX card)
- Add Bug99 debugger support
- Expose the memory heatmap
- Add cassette support
