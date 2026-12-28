# WHT SCSI card

Covers the SCSI card with DSR 1.5 and 1.6b (`docs/scsi.md`). Use the test build and the MCP server (`docs/debugging.md`). Needs both DSRs in the ROMs folder, `extended_basic.rpk` and `editor_assembler.rpk` in `library/carts/`, and the git-ignored `CD-CMD14.dsk` and `CD-MGR.dsk` in `library/disks/`. Make the images in `library/disks/COLLECT/scsi/`.

1. `tools/scsi-check/run.sh`. Expected: `ok`.

## Files

2. `scsi` `new_image` a 32 MB `t0.img` and a 260 MB `t6.img`; `insert` them at `id` 0 and 6; `set` `enabled: true`. Expected: fitted at >1200 with DSR 1.5; the title screen appears (the DSR got its reset interrupt).
3. Extended BASIC: save a program to `SCS1.PROG` and `SCS7.PROG`, `NEW`, `OLD SCS7.PROG`, `LIST`; write 60 INTERNAL, VARIABLE 254 records to a file on each and compare them. Expected: 0 errors.
4. `set` `dsr: 1.6b`, `block_mode: true`; `cru` `record` from >1200 to >120C; write files as in step 3. Expected: the log has `SBO` at R12 >1204, >1206 and >120C. Read them back with 1.6b, then with `dsr: 1.5`. Expected: 0 errors.
5. MAME: `chdman createhd -c none` from `t0.img`; `mame ti99_4a -ioport peb -ioport:peb:slot2 32kmem -ioport:peb:slot4 whtscsi -ioport:peb:slot4:whtscsi:scsibus:0 harddisk -hard t0.chd -cart extended_basic.rpk`. Expected: MAME reads the files, and TiMac reads files MAME saves on the CHD.

## App

6. Disk Explorer, paused: import a TIFILES file into SCS1, rename one, delete one. Expected: the TI reads the new file, and later saves don't overlap. The SCSI tab shows the card and each device; the Log lists the commands.
7. Settings > Disks: change the DSR and the block mode switch (shown with 1.6b). Expected: the console resets with the new setting.
8. `insert` a CUE without its BIN, an empty ISO, a compressed CHD. Expected: refused. A write-protected image: `(read-only)`, and OPEN for OUTPUT gives I/O ERROR 06.
9. `set` `cru` to >1100 with the HFDC, and to the IDE card's base. Expected: refused, naming both cards.
10. A ROMs folder with only `ti99_4a.zip`. Expected: the card isn't fitted, its switch is disabled, and `set` `enabled` says why.
11. `save_state`, change a file on SCS1, `load_state`. Expected: a warning that the image has changed.
12. IDE1, DSK2 and `PI.STATUS` still work with the card on.

## CDs

13. `insert` an ISO at ID 3 and a CUE with a data track and audio tracks at ID 4; `set` `cru: >1000` (below the HFDC). E/A option 5, `DSK1.CD-CMD/1`, ENTER twice. Expected: the CD's title page, then its files; F2 shows a text file. `5` at the first screen opens the CUE's disc. ENTER on a TIFILES file restores it to `DSK2.`.
14. `DSK1.CD-MGR/1` with DSR 1.6b in block mode. Expected: the title page and the files.
15. `xas99.py -R cdaudio.a99`, `load_object` with `start: START`. P plays track 2, A pauses, R resumes, S stops, Q shows the position (byte 3 of the answer: 11 playing, 12 paused, 15 stopped). Expected: `scsi` `state` advances 75 sectors a second while playing, and stands still when paused or while the emulator is paused; the tone is clean by ear. With a different tone on each side of the track, View > Record Movie… records each on its own side only.
16. Without `-AutomationMenu`: Disks > SCSI ID 4 > Insert Hard Disk or CD…, choose the CUE. Expected: a second panel asks for its folder; after quitting and relaunching, the disc is still there.
