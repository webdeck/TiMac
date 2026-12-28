# CF7+ and nanoPEB

Needs `CF7A+ DSR.bin` and `NanoPEB EEPROM Dump.bin` in the ROMs folder, Extended BASIC, Editor/Assembler, and a folder granted to the test app (`open -g -a <app> <folder>`). Tool calls are the MCP server's (`docs/mcp.md`). Run `tools/cf7-check/run.sh` first.

## Setup

1. Settings > Disks: disk controller **None**.
2. `cf7` `new_image` `four.cf7`, `volumes` 4; `insert` it; `set` `adapter` `cf7`.
   Expected: `CRU >1100`, `VOL1`–`VOL4`, mounts 1, 2, 3.

## Each adapter (`cf7`, then `nanopeb`)

1. In Extended BASIC, type a program, `SAVE DSK1.TEST`, `NEW`, `OLD DSK1.TEST`, `RUN`. Expected: it runs.
2. `CALL MOUNT(2,4)`, `SAVE DSK2.ONFOUR`, `reset`, `OLD DSK2.ONFOUR`. Expected: it loads; `cf7` `state` shows DSK2 = volume 4.
3. `SAVE DSK3.GONE`, `CALL FORMAT(3)`, `OLD DSK3.GONE`. Expected: I/O ERROR 02.
4. CFMGR (its build for the adapter) from Editor/Assembler option 5, then 3, 6. Expected: `MAX VOLS: 4`, model `TiMac CF Card`.
5. XMOUNT (`CF7XMOUNT.dsk` in volume 2, no `LOAD` program in volume 1): in Extended BASIC `CALL INIT`, `CALL LOAD("DSK2.XMOUNTOBJ")`, `CALL LINK("XMOUNT",3,8)`. Expected: `cf7` `state` shows DSK3 = volume 8, also after `reset`. `CALL LINK("MOUNT",3,9)` changes DSK3 only until a reset.
6. nanoPEB only: CF2K (`DSK1.CF2K` from E/A 5), H twice, FCTN-X, ENTER lists the volumes. Open volume 2, `A`, FCTN-6, `C`, an empty volume's number, ENTER. Expected: the same files, byte for byte, in both volumes' exports.

The nanoPEB's title screen says `NANOPEB-F18 V1`, on a TMS9918A and on an F18A-class VDP.

A copy of a real card, if there is one (`library/disks/COLLECT/CF7/nanopeb-card.cf7`, git-ignored; insert a duplicate): `state` lists its volumes, and its files load on the TI.

## nanoPEB serial

1. `serial` `connect` `RS232/1` to a file. Open `RS232.BA=9600`, print a line, input one, `send` a line. Expected: both arrive.
2. Paused: `cru` `set` >1300 = 1, >1302 = 0, >1366 = 1 (transmit interrupt). Expected: INT1 clear. >1302 = 1: INT1 set.
3. `serial` `state`. Expected: no `RS232/2` or `PIO/1`.

## Mac side (paused)

1. `cf7` `import` a 90K disk into volume 4, `export` it. Expected: same as the disk except the size bytes (>0A–0C) and the freed bitmap bits.
2. Disk Explorer > CF: pick volumes by number (99 clamps to 4) and name, rename, delete, export and import a file, Load Disk into Volume…, Export Disk…. Expected: the TI loads the renamed file after `resume`.
3. Quick Look a `.cf7`. Expected: each formatted volume's catalog.
   Set up the test build's extension as in `docs/disks.md`. A generic icon can mean Finder is running an older test build's extension, such as one in a worktree: `pgrep -fl TIFilePreview` shows its path, `pluginkit -r <path>` unregisters it, then try a fresh copy of the file.

## Conflicts and state

1. HFDC on, then the CF7+ to >1100. Expected: refused. To >1000: refused (video memory). To >1200: boots. With a floppy in the HFDC's DSK1, SAVE and OLD use it, not the card. The Myarc Disk Controller refuses >1000 too.
2. RS232/PIO card 1 on, then nanoPEB. Expected: refused, naming >1300.
3. TI Disk Controller and the CF7+ at >1000. Expected: boots, and DSK1 is the CF's.
4. `save_state`, `cf7` `insert` "", `load_state`. Expected: the card is back.
5. On the nanoPEB, save while a program waits at `INPUT #1` on `RS232`, reset, restore, then `send` a line. Expected: the program gets it.
6. 8-bit mode: a breakpoint on reading >5E01 (`{"kind":1,"address":24065}`), then CFMGR 3, 6. Save after an odd number of hits in `8-bit transfers`, eject and reset, restore, clear the breakpoint, `resume`. Expected: the model still reads `TiMac CF Card`.
