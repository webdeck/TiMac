# CorComp Disk Controller and Rev A

The CorComp cards (`docs/disks.md`). Launch with `-MCPServer YES -AutomationMenu YES -DiskController corcomp -TIPIEnabled NO` (or `corcompRevA`), and grant the repo folder. The TIPI answers DSK1–4 first, so it stays off. Use copies of blank images in a git-ignored folder (for example `library/disks/COLLECT/fdctest/`), never your own disks: eject every drive first (Disks > DSKn > Eject), since drives come back from the last session.

## 1. Every format

1. Insert, in order: an SSSD blank (`Empty_Disk_000.dsk`), a 40-track DSDD (`Empty_Disks_DSDD_360K/`), an 80-track DSSD (`Empty_Dsk_000_80.dsk`), an 80-track DSDD (`Empty_Disks_80T_DSDD_720K/`). The Disk Explorer shows DSK1–4 with those names.
2. Extended BASIC: `10 PRINT "GOT LINE ";20`, then for n = 1–4: `SAVE DSKn.PROG`, `NEW`, `OLD DSKn.PROG`, `RUN`. Expected: `GOT LINE  20` each time, no I/O error.
3. Eject DSK4, insert `blank80hd.dsk`. Expected: the Disk Explorer shows the orange warning "The CorComp Disk Controller can't read this disk: It's a high-density (MFM) disk." `SAVE DSK4.PROG` gives `* I/O ERROR 66`.

## 2. Head step switches

1. `cru` `record` from 1120 to 113E, `OLD DSK1.PROG{READY}`, `cru` `stop`, `log`. Expected: TB >1124 reads 1 and TB >112C reads 0 (6 ms).
2. Settings > Disks: DSK1 head step 3 ms. Repeat. Expected: both read 0. Set it back to 6 ms.

## 3. Saved state

1. `pause`, `save_state cc`, `resume`, `NEW`, `pause`, `load_state cc`, `resume`.
2. `OLD DSK2.PROG`, `RUN`. Expected: `GOT LINE  20`.

## 4. Warnings when switching

1. With an HD disk inserted, choose the TI Disk Controller in Settings > Disks (without `-AutomationMenu`, which skips the alert). Put the HD disk in DSK1–3: the TI controller has only three drives, so its alert lists only those. Expected: the reset alert lists the HD disk; then choose a CorComp card: it lists only HD disks, not DSDD ones.

## 5. Rev A's four DSRs

1. Put `cc_mgbank1.bin` (October 11) in the ROMs folder, make `ccfdc_v89mg_title.bin` and `cc_mgbank1_title.bin` there (`tools/make-corcomp-title-rom.py`), and choose the folder again. Insert a blank disk copy in DSK1 and a copy of `GAMES/PLATFORM/TIREX.dsk` in DSK3.
2. With `corcompRevA`, pick each DSR in Settings > Disks. Expected: the console resets. The title screen's top line is `DOS (C) 1986 MILLERS GRAPHICS`, or with "TI title screen", the title screen is TI's own.
3. Part 1's step 2 on DSK1. Expected: `GOT LINE  20`.
4. `CALL RUN("DSK3.TIREX-A")`, which uses the code the two builds differ in. Expected: TI-REX's title within 18 s.

## 6. The 1984 DSR, on both cards

1. Put its two files in the ROMs folder (`docs/roms.md`). Insert a copy of `TOOLS/DISK/CC-DiskMan23.dsk` in DSK1 and a blank disk copy in DSK2. For each card, launch with its own `-DiskController` and pick "CorComp, 1984, menu screen" in Settings > Disks. Expected: a "9900 DISK CONTROLLER" menu; Space shows color bars.
2. Press 1. Expected: after about 10 s, Disk Manager V 2.3. 2, 4 (Initialize), drive 2: its configuration allows single-sided disks only. Expected: "DISK INITIALIZATION COMPLETED", and the image is 90K.
3. Part 1's steps 1 and 2, starting Extended BASIC from the menu. Expected: `GOT LINE  20` on every drive.
4. `10 CALL INIT :: DELETE "LD-CMDS"`, `20 CALL LINK("MPOKE")(12288,0,77)`, `30 CALL LINK("MPEEK")(12288,0,A)`, `40 PRINT A`. Expected: 77.
5. Put `9900cesFIXED.bin` in the ROMs folder, pick "CorComp, 1984, TI title screen" and repeat steps 2–4. Expected: the TI title screen; `CALL MGR` in TI BASIC loads the Disk Manager.

Run 2026-12-18 (TiMac Test build, MCP tools): parts 1–4 passed (Rev A through the alert only).
Run 2026-12-27 (TiMac Test build, MCP tools): part 5 passed with all four DSRs; the choice also survived a relaunch and a saved state, and with its file missing MAME's DSR ran and that choice was disabled.
Run 2026-12-27 (TiMac Test build, MCP tools): part 6 passed; step 2 on the original card only. The choice survived a relaunch and, on the original card, a saved state; on Rev A, with one of the two files missing, MAME's DSR ran and the choice was disabled.
Run 2026-12-27 (TiMac Test build, MCP tools): part 6 step 5 passed on both cards, the format on Rev A only.
