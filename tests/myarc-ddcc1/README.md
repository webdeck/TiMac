# Myarc Disk Controller (DDCC-1)

The Myarc DDCC-1 (`docs/disks.md`). Launch with `-MCPServer YES -AutomationMenu YES -DiskController myarcDDCC -TIPIEnabled NO` and grant the repo folder. Use copies of blank images in a git-ignored folder (for example `library/disks/COLLECT/fdctest/`), never your own disks: eject every drive first (Disks > DSKn > Eject).

## 1. Every format (WD1770)

1. Settings > Disks: Controller chip WD1770. Insert an SSSD blank, a 40-track DSDD, an 80-track DSSD and an 80-track DSDD (see `tests/corcomp-fdc/`).
2. Extended BASIC: `10 PRINT "GOT LINE ";20`, then for n = 1–4: `SAVE DSKn.PROG`, `NEW`, `OLD DSKn.PROG`, `LIST`. Expected: the line lists each time.
3. Swap DSK4 for `blank80hd.dsk`. Expected: the Disk Explorer warns "The Myarc Disk Controller can't read this disk: It's a high-density (MFM) disk."; `SAVE DSK4.PROG` gives `* I/O ERROR 66`.

## 2. WD1772

1. Controller chip WD1772 (resets the console; the head step pickers now offer 2 ms). Put the 80-track DSDD back in DSK4.
2. `OLD DSK4.PROG` (written by the WD1770), add `20 PRINT "WD1772 OK"`, `SAVE DSK1.P2`, `SAVE DSK4.P2`, `NEW`, `OLD DSK1.P2`, `RUN`. Expected: both lines print; `OLD DSK4.P2` lists line 20.
3. Disk Explorer > Log: entries read `WD1772 DSKn`, and status >80 says "motor on" (not red).
4. Set the chip back to WD1770.

## 3. Head step switches

1. `cru` `record` from 1104 to 110E, `OLD DSK1.PROG{READY}`, `stop`, `log`. Expected: after `SBO >1108` (select DSK1), `TB >110E` reads 1.
2. DSK1 head step 20 ms, repeat. Expected: it reads 0. Set it back to 6 ms.

## 4. Saved state

1. `pause`, `save_state myarc`, `resume`, `NEW`, `pause`, `load_state myarc`, `resume`, `OLD DSK2.PROG`, `RUN`. Expected: `GOT LINE  20`.

Run 2026-12-18 (TiMac Test build, MCP tools): parts 1–4 passed.
