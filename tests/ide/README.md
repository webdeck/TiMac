# Nouspikel IDE card

Covers the IDE card with Fred Kaal's IDE DSR v18 and Du2k (`docs/ide.md`). Use the test build and the MCP server (`docs/debugging.md`). Needs the git-ignored disks in `library/disks/COLLECT/ide/` (`IDEDSR18.dsk`, `DU2K31.dsk`) and `editor_assembler.rpk`, `extended_basic.rpk` in `library/carts/`. The loader reads its own keys: send menu keys with `type` and `key_ms` 100.

## Setup

1. `ide` `set` `enabled: true`. Expected: fitted at a free CRU base (>1000, or >1200 when the TIPI is at >1000); the console resets.
2. `ide` `new_image` `path: library/disks/COLLECT/ide/a32.img`, `size_mb: 32`, `name: TEST`; `ide` `set` `master` to it.
3. `open` `IDEDSR18.dsk` (DSK1) and `DU2K31.dsk`.

## Load the DSR

4. `ide` `clear_sram`. Open `editor_assembler.rpk`, `type` `" {READY}2{READY}5{READY}DSK1.IDELOAD{ENTER}"`.
   Expected: "No configured IDE device found" and the menu.
5. `1` then the CRU digit (`2` for >1200), with `key_ms`. Expected: "Probing for clock chip BQ4847/4802" without "No clock chip detected"; every page "Ok"; "Set DSR options... Ok". (The 1398 Hz key tone sounds until the load ends: interrupts are off.)
6. ENTER. Expected: "IDE device found @ CRU >1200 with RTC type BQ4847".

## Files and clock

7. Extended BASIC: `CALL IDEST`. Expected: IDEDSR V18, the CRU, IDE1 STATUS >1001, CLOCK CHIP BQ4847, BATTERY OK.
8. `10 PRINT "IDE WORKS"`, `SAVE IDE1.TEST`, `NEW`, `OLD IDE1.TEST`, `RUN`. Expected: IDE WORKS. `CALL IDEDIR("IDE1.")` lists TEST.
9. `CALL IDESC(13,45,10,12,20,2026)` then `CALL IDETD`. Expected: 13:45:1x SU 12-20-2026.
10. Quit and relaunch. Expected: `ide` `state` says the SRAM holds a DSR; `OLD IDE1.TEST` still works.

## Settings, menus, explorer

11. `open_window` `settings` `Disks`; `ui` `list`. Expected: the IDE card group with CRU, Clock chip, Master/Slave rows, New IDE Image…, Import SRAM…, Clear SRAM….
12. `menu` `list` `Disks`. Expected: IDE Master and IDE Slave submenus and New IDE Image… at the bottom.
13. `open_window` `diskExplorer` `IDE`, then `Clock`. Expected: the CRU bits, SRAM page, each drive's registers (status ">50 DRDY DSC"); the chip and a ticking time. With the card off, the tab picker has only Catalog, Sectors, Track, Log.
14. Disk Explorer: IDE1 under **IDE card** catalogs TEST; the Log shows "IDE master" commands.

## bq4852

15. `ide` `set` `clock: bq4852`, `clear_sram`, rerun steps 4–6. Expected: "Clock chip BQ4852 detected", `IDE-BQ4852` loaded, RTC type BQ4852.
16. Loader option 7, set 2026 12 20 11 30 00, any key, ENTER, option 7 again. Expected: "(set)" and the current time 11:30:0x 12/20/2026.

## Partitions

17. `ide` `new_image` 64 MB as the slave. Du2k (E/A 5 `DSK3.DU2K`): option 4, 1, 2 shows Total sectors >00020000 (open this first; see `docs/ide.md`). Then option 2, S; C 1 (cursor left into the field with FCTN-S) `00008000`; C 2 `00010000`; S, Y.
    Expected: `ide` `state` lists IDE2 slave partition 1 start 1, 32768 sectors, and IDE3 partition 2 start 32769, 65536 sectors.
18. Du2k option 4, 1, 3, label PART2, Y. In XB: `SAVE IDE3.PT`, `OLD IDE3.PT`, `RUN`; `CALL IDEDIR("IDE3.")` lists PT. Disk Explorer IDE3 (PART2) lists PT.

## CHD and saved state

19. Make a 512-byte-sector CHD of a formatted image (`CHDFile.createHardDisk` with `sectorBytes: 512`, see `docs/ide.md`), set it as master. Expected: `OLD IDE1.HELLO` loads; `SAVE IDE1.CHDW` then `CALL IDEDIR("IDE1.")` lists it.
20. Pause, `save_state`, reset, `load_state`, resume, `RUN` and `CALL IDEDIR`. Expected: both work.

## Utilities

21. Dm2k (E/A 5 `DSK4.DM2K`): ENTER, FCTN-0 `DSK1`, A, C, `IDE3`. Expected: 17 files are copied, and FCTN-0 FCTN-3 `IDE3` lists them with the same byte counts.
22. E/A 5 `IDE3.IDETEST`, CRU digit, Y three times. Expected: tests 4–9 "Ok", "Clock chip BQ4852 detected". Afterwards, reload the DSR (steps 4–6).
23. Turn the TIPI off. Set `library/disks/COLLECT/ide/fat16.img` as the slave, `COPYFAT13.dsk` in DSK2 and a blank DSSD disk in DSK3, then reset. E/A 5 `DSK2.COPYFAT`, ENTER. Expected: the info screen shows "IDE slave : FAT16", 65536 sectors, 4 sectors per cluster.
24. ENTER, `\` ENTER. Expected: IDETEST and DM2K are listed as PGM. Select IDETEST with FCTN-2, then FCTN-6 C; at DST type `IDE1`. Expected: IDE1 catalogs IDETEST, and E/A 5 `IDE1.IDETEST` starts.
25. `\DSK` ENTER, cursor to IDEDSR18.DSK (720 DSK), C, 3. Expected: after about a minute, DSK3's file is byte-identical to `IDEDSR18.dsk`.
26. E/A 5 `DSK1.IDEDRIVE`, CRU digit. Expected: every command err=00, diagnostic res=01; option 3 shows "TiMac IDE Disk" and the image's cylinders, heads and sectors.
27. Move the TIPI above >1100 (Settings > TIPI) and the card to >1000. Dm2k: FCTN-0 `IDE1`, FCTN-8 `DSK1`. XB: `CALL IDEDSK(1)`, `10 PRINT "FROM IDE DSK1"`, `SAVE IDE1.DSK1.EMU`, `NEW`, `OLD DSK1.EMU`, `RUN`. Expected: FROM IDE DSK1. Add line 20, `SAVE DSK1.EMU`, `OLD IDE1.DSK1.EMU`, `LIST`. Expected: both lines, and DSK1's floppy has no EMU. `CALL IDEDSK(0)`, `OLD DSK1.EMU`. Expected: I/O ERROR 07.
28. Disk Explorer IDE1, Sectors. Expected: sector 0 decoded as the volume header with a link to the DSK1 subdirectory; following it shows DSK1's header (1 file, parent the root). With a FAT drive as the slave, IDE2 shows "not a TI volume" and "No TI-99 file system found".
29. Build an SRAM image from the page files (see `docs/ide.md`), set its name in the Automation State panel's File names, and press Import SRAM… in Settings > Disks. Expected: "Imported IDE SRAM" as the last message; `CALL IDEST` shows DSK1 EMULATION ON, and `OLD IDE1.HELLO` runs.
30. Quick Look (test extension registered as in `docs/disks.md`) on `part64.hda` (a copy of the partitioned image), `chd32.chd`, `fmt32.hda` and a FAT16 `.hda`. Expected: partition 1 "No TI-99 file system found." and partition 2's files; the CHD's files and its DSK1 directory; HELLO; "No TI-99 file system found."
31. Set the Automation State panel's File names to a `.hda` file, then Disks > IDE Slave > Insert IDE Drive…. Expected: `ide` `state` lists it; after a reset its volumes load (`OLD IDE3.PT`).
32. Disks > New IDE Image… and Settings > Disks > New IDE Image… (File names `ide/x.img`). Expected: a 32 MB image with an IDEDISK volume, inserted as the master; `SAVE IDE1.X` then `CALL IDEDIR("IDE1.")` lists it.
33. Run a loop that writes to an IDE drive (`OPEN`/`PRINT #`/`CLOSE` in XB, not `CALL IDEDIR`, which XB allows only in immediate mode) with the emulator window in front. Expected: that drive's title bar icon turns red; a reading loop turns it green.
34. A 64 MB FAT32 `.hda` (see `docs/ide.md`) as the slave, CopyFat: the info screen says FAT32; copying a V9T9 file to IDE1 and a `.DSK` to a blank floppy both work.
35. Assemble `clk.a99` (`xas99.py -R -i clk.a99 -o CLK`, then `xdm99.py` onto a disk), set `ide` `clock: rtc65271`, run `DSK4.CLK` from E/A 5, `peek` >2000 twice a few seconds apart. Expected: 11:30 on 20 Dec 2026 in BCD, seconds counting. Repeat with `clock: bq4842` and `peek` >2010 (year >26 at >201D). Expected: the same.

