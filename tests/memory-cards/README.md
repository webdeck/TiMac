# Myarc MEXP-1, CorComp Memory Plus, Foundation 128K and Horizon RAMdisk 4000B

Needs `ti99_myarcmem.zip` in the ROMs folder, and for the CorComp its two DSR `.bin` files (`docs/roms.md`). Launch with `-MCPServer YES -AutomationMenu YES`; insert `extended_basic.rpk`. Details: `docs/memory-cards.md`.

## Myarc

1. With the TIPI at >1000 and the Myarc base saved as >1000, choose Myarc 512K in Settings > Memory (or `ramdisk set memory=myarc512` without `myarc_cru`).
   - Expected: accepted at >1900 (the free choice); Settings shows the CRU picker on >1900. `ramdisk set memory=myarc512 myarc_cru=>1000` is refused: "The TIPI and the Myarc … would both be at CRU >1000".
2. `ramdisk set memory=myarc512 myarc_cru=>1900`.
   - `ramdisk state`: "Myarc 512K at CRU >1900, bank 0". `cru state` lists the card at >1900 with bit names. `myarc_cru=>1200` is refused.
3. `pause`, `cru set` r12 >1900 value 1, `peek` >40C2, >52DC, >5CE6.
   - Expected: each reads >1900 (the DSR patch).
4. PC breakpoint at >5CB6, `reset`. Expected: hit once (patched power-up runs).
5. Bank switching: `poke` >A000 = 5AA5 in bank 0; set CRU >1908 = 1 (bank 8); >A000 reads 0000; `poke` 1234; back to bank 0; >A000 reads 5AA5.
6. Myarc 128K at >1900: `cru set` >1902 = 1 (bank 1), `poke` >A000 = 1281; >1906 = 1 too (bank 5): >A000 still reads 1281 and `ramdisk state` says bank 1. Bank 2 (>1904) reads 0000. In XB, `CALL PART(32,64,32)` (total 96) is accepted, RD file write and read back prints `GOT SMALL CARD`, `CALL RDDIR` shows USED 2, AVAILABLE 252; `CALL PART(32,64,0)` is SYNTAX ERROR.
7. RAM disk, in Extended BASIC: `CALL PART(32,400,0)` gives SYNTAX ERROR (sum isn't 480); `CALL PART(32,400,80)` is accepted. Then write `HELLO RAMDISK` to `RD.TEST` and read it back: prints `GOT HELLO RAMDISK`. `CALL RDDIR` lists TEST, 2 sectors, D/V 80.
8. With `cru record` from >1000 to >10FE during `CALL RDDIR` and its key press: only the console's DSR scan (PC >0Axx) touches >1000.
9. Keep RAM: `ramdisk set myarc_keep=true` before writing `RD.TEST` in step 8 (turning keep on loads the saved RAM file at once, replacing what's in RAM), then `quit`, relaunch, XB: `CALL RDDIR` still lists TEST and reading `RD.TEST` prints `READ HELLO RAMDISK`. `ramdisk clear card=myarc`: `CALL RDDIR` gives SYNTAX ERROR (no partition).
10. Settings > Memory shows Myarc CRU Address >1000/>1900 and Keep RAM when off with Clear RAM….
11. The "128K BYTE O.S." menu entry needs RAM at >6000, so it doesn't show with a ROM cartridge.
12. Myarc XB II: insert `supersp2myxbii.rpk`, `XBII211.DSK` in DSK1, `CALL PART(128,384,0)` from TI XB first. Without the disk, choosing 3 shows `CAN'T FIND FILE "128KOS"`.
    - At >1900: the menu shows "3 FOR 128K BYTE O.S.", it loads, then crashes (PC >007E). Expected: `128KOS` hardcodes CRU >1000.
    - Move the TIPI to >1300, `ramdisk set myarc_cru=>1000`, choose 3: Myarc BASIC V2.11 runs its MYARC demo. FCTN+4, then write `MYARC XB II` to `RD.XB2` and read it back: prints `GOT MYARC XB II`. Put the TIPI back at >1000.
12a. Disk Explorer, Myarc 512K at >1900: after `CALL PART(32,400,80)` and RD.TEST (step 7), **Myarc RAM disk** lists RD with TEST. `CALL PART(128,384,0)`, write RD.T128 and a big file (`FOR I=1 TO 420`, `PRINT #1:"REC"&STR$(I)&RPT$("X",70)` to RD.BIG, about 4 minutes): the Catalog shows BIG (141 sectors) and T128, and View Contents on BIG ends at REC420 (its sectors cross from bank 4 to bank 8). Pause, rename T128 in the Catalog, resume: `CALL RDDIR` lists the new name. `SAVE RD.LIVEPROG` shows up while running. New Directory is off.
    - `CALL PART(128,304,80)`, then 100 records of DIS/FIX 255 (`PRINT #1:"ROW"&STR$(I)&RPT$("Y",200)`) to RD.SPOOL: sectors 34–133, View Contents ends at ROW100.
    - Myarc 128K: `CALL PART(32,64,32)`, the same 100 records: View Contents ends at ROW100 (bank 1 to bank 2), the drive shows 255 sectors. With RD selected, `CALL PART(32,32,64)`: the heading changes to 127 sectors and the catalog empties.
13. Save state: Myarc 512K at >1900, bank 2 (>1904 = 1), `poke` >A000 = C0DE, `save_state`; write 1111 to bank 1 and 2222 to bank 2, select bank 0; `load_state`. Expected: `ramdisk state` says bank 2, >A000 = C0DE, bank 1 reads 0000.
14. A `.tistate` saved by the previous build (no card fields) loads and runs on (XB answers `PRINT 6*7`).
15. Missing ROM: choose a ROMs folder without `ti99_myarcmem.zip`. Settings > ROMs shows it Not found; Memory greys out Myarc 128K/512K with "The Myarc card needs ti99_myarcmem.zip in the ROMs folder."; `ramdisk state` adds "(no DSR ROM)".

## Foundation

1. Put `foundation_dskx.bin` in the ROMs folder. Settings > Memory: Foundation 128K. Expected: `ramdisk state` says "Foundation 128K at CRU >1E00, bank 0, DSR dskx", and Extended BASIC's `SIZE` says 24488 BYTES OF PROGRAM SPACE FREE.
2. `DELETE "MEMINIT"`, then `10 OPEN #1:"MEM96",FIXED 255,INTERNAL,RELATIVE :: P$=RPT$("*",200)`, `20 FOR I=0 TO 351 :: PRINT #1,REC I:STR$(I)&P$ :: NEXT I`, `30 FOR I=351 TO 0 STEP -1 :: INPUT #1,REC I:A$ :: IF A$<>(STR$(I)&P$)THEN B=B+1`, `40 NEXT I :: PRINT "BAD";B`. About 2 minutes. Expected: `BAD 0`.
3. `MEM96A`, `B` and `C` with `FIXED 128`: write and read records 0 and 255 (191 on `C`). Expected: each reads back its own. Record 256 of `MEM96A` gives I/O ERROR 35. So does record 192 of `C`; with `foundation.bin` don't try that, the DSR overwrites itself (`docs/memory-cards.md`).
4. `DELETE "MEMINIT"`, then save three programs as `DSKX.TEST`, `DSKX.SECOND`, `DSKX.THIRD`. Expected: each loads with `OLD` and `RUN "DSKX.TEST"` works from a program; a fourth gives I/O ERROR 64.
   - `DELETE "MMM"`: `screenshot` shows the Memory Map with the three files. `D`, `3`, Enter deletes the third; `R`, `2`, Enter, `FILE2`, Enter renames; `I`, `Y`, Enter deletes all. FCTN-9 returns to BASIC with its screen intact.
   - Write 100 records to `DSKX.SEQ` (`DISPLAY,VARIABLE 80`) and read them until `EOF(1)`: about 20 seconds, 100 records, all right.
   - With Foundation DSR set to Memory files: `SAVE DSKX.TEST` gives I/O ERROR 63, and `MEM96A` works.
5. `cru set` >1E02 and >1E04 to pick each bank, `poke` >2000 and >FFFE differently in each. Expected: each bank reads back its own; `reset` returns to bank 0.
6. `save_state`, change the RAM, `load_state`. Expected: bank and RAM as saved.
7. `ramdisk set horizon=true horizon_cru=>1E00`. Expected: refused, naming both cards.
8. Put `F-XB212.ROM` in the ROMs folder too. Settings > ROMs lists it as "Myarc RAM disk". Settings > Memory > Foundation DSR: Myarc RAM disk. Expected: after the reset `ramdisk state` ends "DSR myarc".
   - In Extended BASIC, `CALL PART(32,64,32)`, then step 2's program with `RD.BIG`, `FIXED 254` and records 0–199. Expected: `BAD 0`, and `CALL RDDIR` lists BIG as 201 sectors, I/F 254.
   - `SAVE RD.PROG`, `reset`, `OLD RD.PROG`. Expected: it loads. `CALL PART(32,64,0)` gives SYNTAX ERROR.
   - `CALL RDTEST` (about 30 seconds at Maximum speed). Expected: GOOD RAM BANK 0 to 3.
   - `library/carts/LANGUAGE/ASM/supersp2myxbii.rpk`, `XBII212.DSK` in DSK1, choice 3. Expected: MYARC BASIC V2.12. `save_state` there, change the DSR, `load_state`: back in it, with DSR myarc.
9. Quit, take `F-XB212.ROM` out of the folder, launch. Expected: DSR dskx, and Myarc RAM disk greyed out in the picker.

## Horizon

1. `ramdisk set memory=32k horizon=true horizon_cru=>1400 rambo=true`.
2. With CRU >1400 on and page 1 selected (>1402 = 1): `poke` >5800 = ABCD, >4000 = AA01. Page 0: >5800 reads 0000.
3. RAMBO: >141E = 1. >6000 reads page 0, >7000 reads ABCD (page +1: the A3/A4 swap). >141E = 0: >6000 shows the cartridge again.
4. Wait 5 s: `Application Support/Horizon/horizon.nvram` in the app container is 2,105,344 bytes (2 MB + 8K).
5. `quit`, relaunch: >4000 = AA01 and >5800 = ABCD (page 1) persist.
6. `save_state x`, `ramdisk clear`, `load_state x`: >5800 reads ABCD again.
7. Memory Explorer: segments CPU / Myarc Page / Horizon Page, mapper strips; the Horizon page link shows page >001 with ABCD at `>001:000:`.
8. On-card 32K: `ramdisk set memory=none card_32k=false`, XB `SIZE`: 11840 BYTES FREE. `card_32k=true`: 11840 BYTES OF STACK FREE, 24488 BYTES OF PROGRAM SPACE FREE. Then `memory=32k` alone is refused ("card_32k needs memory none").
9. RAMBO with the GRAM Kracker: `ramdisk set rambo=true` (Horizon at >1400, on-card 32K), `gramkracker fit`, switch 4 Bank 1, switch 5 Loader Off, XB in its slot. From XB, `CALL INIT`, `CALL LOAD` this at >3000 and `CALL LINK` it (DEF entry at >3FF8, >2004 = >3FF8, as `tests/9901-mask-writes/make_call_load.py`): `LWPI >3100; LIMI 0; LI R12,>1400; SBO 0; SBO 15; LI R0,>BEEF; MOV R0,@>6000; SBZ 15; MOV @>6000,R1; JMP $`.
   - Expected: R1 = >0002 (XB's ROM once RAMBO is off); `cru set` >141E = 1, `peek` >6000 = BE EF (the Horizon got the write); `gramkracker save`, offset >10000 = BE EF (the GK's bank 1 got it too). Restore the GK's GRAM afterwards (this overwrites the first word of bank 1).
10. Memory Explorer, Myarc Page view: screenshots paused and running are pixel-identical.
11. Conflict: `ramdisk set horizon=true horizon_cru=>1100` with the HFDC at >1100 is refused ("The Myarc HFDC and the Horizon RAMdisk would both be at CRU >1100…"); clicking >1100 in Settings shows the same alert and keeps the old base.
12. CRU Explorer / `cru state names=true` lists the Horizon's bits (ROS and page, page bits, chip bank bits, ROS bank, RAMBO).
13. ROS 8.42c (`library/disks/TOOLS/DISK/ros842c_20200327.dsk`, docs: github.com/horizonramdisk/Horizon-Ramdisk-ti994a/wiki/CFG): Horizon at >1200, XB, `RUN "DSK1.LOAD"`, 1 (CONFIG). CFG detects the RAM size and the TIPI and HFDC. `L`, `DSK1.ROS842CC`: "Success! ROS loaded/CRC OK". `D`: drive 5, a name, size. In XB write and read `DSK5.TEST`, `SAVE DSK5.PROG`; `quit`, relaunch, `OLD DSK5.PROG` and `RUN` work.
    - Sizes checked: 16×128K (CFG says 2048K, drive 5 at 1600 sectors), 16×512K (8192K, drives 5–8 at 3200 sectors; DRIVE7 sits 2.35 MB into the file), 4×128K with ROS 32K (512K, 1000 sectors).
    - With "Powerup On? Y" the ROS starts the cartridge's first program at power-up. Wait for its menu, then `{WAIT 2000}{FCTN+4}` and check for BREAKPOINT before typing.
    - Settings Save RAM… writes the file (557,056 bytes for 512K + 32K ROS); Restore RAM… (File names field set) brings drive 5 back.

14. Disk Explorer (after 13, ROS 8.42c with drives formatted in CFG): the drives show under **Horizon RAMdisk** by name and volume. XB `SAVE DSK5.HELLO` and a DIS/VAR 80 file written from XB appear in the Catalog while running. Pause, rename the DIS/VAR file in the Catalog, resume: XB `OPEN` and `INPUT` it under the new name. Track says "A RAM disk has no tracks."
    - 16×512K (`ramdisk set chip_size=512 chip_count=16`): CFG drives 5, 6, 8 at 3200 sectors and E at 1003 (made 1008). XB `SAVE DSK8.FAR8`, `SAVE DSKE.FARE`; both show in the Catalog. Use a letter no other card has: with the TIPI at >1000, DSK9 goes to the TIPI.
    - With "Powerup On? Y" (or the ROS disk in DSK1, whose LOAD is the ROS menu), break out with `{FCTN+4}` to reach XB.

15. Split, all configurations: `XAS99=…/xas99.py tests/memory-cards/horizon.py <granted folder>` (TI-99/4A, clears the Horizon's RAM). Random CRU writes and memory accesses against a model of the guide. Expected: `0 wrong` on each line.
16. Two RAMdisks: `ramdisk set split=dual horizon_cru=>1200 phoenix_cru=>1600 chip_count=32`, `ramdisk clear`, ROS disk in DSK1, CONFIG. >1200 shows; `N` shows >1600 as a second card, 1024K each. Load the ROS into both, make drive 5 on one and 6 on the other (1600 sectors). Eject the ROS disk (its LOAD starts the menu).
    - XB: interleaved writes to `DSK5.BIG` and `DSK6.BIG` (700 records of INTERNAL, FIXED 254 each) read back without errors. A program saved as `DSK5.PHX` and another as `DSK6.PHX` stay apart, also after `quit` and relaunch.
    - Disk Explorer lists DSK5 and DSK6 (Phoenix). Paused, rename a file on DSK6: XB loads it by the new name.
    - `save_state`, change files, `load_state`: both drives are as saved.
17. Hide switch, in XB with step 16's drives: `ramdisk set hide=true` (or the Settings toggle) resets nothing; `OLD DSK5.…` and `OLD DSK6.…` fail, 32K still works (`CALL LOAD`/`CALL PEEK` at 9984). Off again: both load without a reset.
18. Refused: `horizon_cru=>1600` with `phoenix_cru=>1600` ("both be at CRU >1600"), the same in Settings; `phoenix_cru=>1500`.
19. Geneve, boot ROM 2.00, MDOS 7.46, 512Kx8, 16 chips, `split=phoenix phoenix_cru=>1400`: boots; `GENCFG -disp` lists the Horizon with 0K (its notes say Phoenix isn't supported). `split=single horizon_cru=>1400`: `GENCFG` formats it, and `COPY` to it works.

## CorComp

Move the TIPI off >1000 first (Settings > TIPI, >1300) for steps 1–8. `ramdisk clear card=corcomp` before a size check, so power-up formats the disk again.

1. `ramdisk set memory=corcomp256 corcomp_version=2.42 corcomp_cru=>1000`, `ramdisk clear card=corcomp`. Expected: the MEMORY PLUS … PRESS ANY KEY screen.
2. TI BASIC `CALL RMGR`: RAM-DISK MANAGER 2.42, "ACCESS MEMORY PLUS AS DSK5." `2` then `R`: DSKR FREE 894, USED 2 (896 sectors, 224K). `ramdisk state` shows page 0.
3. Manager `7` (Ram Tests), `Y`: "224K AVAILABLE FOR RAMDISK", three test programs (about 6 minutes), then RAMDISK TEST PASS. Before the page latch took bits 0 and 1, test #2 failed with ERROR FOUND AT >2001.
4. `ramdisk set memory=corcomp512 corcomp_version=3.1`, clear. `CALL RAMGR`: MANAGEMENT SYSTEM 3.1, DSK5. `1` then `R`: FREE 1917, USED 3 (1920 sectors, 480K). `5` (Test Memory Plus), `Y`: 480K, all 15 banks, RAMDISK TEST PASS (about 12 minutes).
5. `ramdisk set corcomp_keep=true`, clear. XB: write `DSK5.XBFILE`, read it as `DSKR.XBFILE`, `SAVE DSKR.PROG`. `DELETE "SD.1"`, then reading `DSK1.XBFILE` works; `DELETE "SD.5"` to go back.
6. Pause, `save_state`, resume, `ramdisk clear card=corcomp`, pause, `load_state`, resume: reading `DSK5.XBFILE` still works.
7. `quit`, relaunch: XB `RUN "DSKR.PROG"` prints GOT CORCOMP 512K V3.1.
8. `cru state names=true`: the card at >1000 with "DSR ROM", "RAM on", "second row" and page names. Memory Explorer: a CorComp Page tab (CorComp: 512K, blocks >2000 and >A000).
9. TIPI back at >1000, memory 32k, then choose CorComp 512K in Settings > Memory: the CRU Address moves to >1400 (DSK6). Picking >1000 is refused with "The TIPI and the CorComp memory card would both be at CRU >1000". XB: write and read `DSK6.SECOND`.
10. v2.42 at >1400: `CALL RMGR` says DSK0 and Ram Tests doesn't start (the manager looks for the card at >1000 only; `docs/memory-cards.md`). TI BASIC writing `DSKR.T` and reading `DSK6.T` works.
11. Move the v3.1 file out of the ROMs folder and relaunch: CorComp DSR shows v2.42 selected and v3.1 disabled; `ramdisk state` says DSR v2.42. Move the v2.42 file out too: the CorComp choices are disabled with "The CorComp card needs its DSR (v3.1 or v2.42, a 16K .bin) in the ROMs folder.", `ramdisk state` adds "(no DSR ROM)", and the ROMs tab lists "CorComp Memory Plus .bin" as Not found. Put both back.

12. Disk Explorer (512K v3.1 at >1400, TIPI at >1000; `ramdisk clear card=corcomp`, `reset`): **CorComp Memory Plus** lists DSKR (RAM-DISK, 1920 sectors). XB: 140 records of DIS/FIX 255 (`PRINT #1:"ROW"&STR$(I)&RPT$("C",200)`) to `DSK5.BIG`: sectors 34–173, 1776 free, View Contents ends at ROW140. Pause; Export as TIFILES (`BIG.tfi`), Delete (1917 free, 3 used), Import TIFILES (File names `BIG.tfi`): FDR 3, data 34–173. Resume: XB `LINPUT` reads 140 records (INPUT fails on these records), and a new `DSK5.NEW1` lands at FDR 4, data 174. 256K: 896 sectors; `DSK5.VIADSK5` and `DSKR.VIADSKR` both listed, 6 used.
    - v2.42, 512K: the 140-record file through `DSK5.` and a `DSKR.` file: FDRs 3 and 4, data 34–173 and 174, 146 used, View Contents ends at ROW140.
    - `DELETE "SD.6"` then write `DSK6.VIASD6`: it shows on DSKR. Don't use a number a floppy drive has (DSK1–4 go to the disk controller first). `DELETE "SD.5"` afterwards.
    - With the Horizon fitted at >1200, the console hangs at power-up (ROS 8.42c needs 32K, and the CorComp at >1400 turns its on later; `docs/memory-cards.md`). Horizon at >1600: boots, both cards' drives listed.

Afterwards: `ramdisk set memory=32k horizon=false split=single phoenix_cru=>1400 hide=false rambo=false horizon_cru=>1200 myarc_cru=>1000 myarc_keep=false corcomp_cru=>1000 corcomp_version=3.1 corcomp_keep=false chip_size=128 chip_count=16 ros_32k=false card_32k=false`, `ramdisk clear`, `ramdisk clear card=corcomp`; the TIPI back at >1000.

Run 2026-12-18 (TiMac Test build, MCP tools): Myarc steps 1–15 passed (step 13: bank 1 read >2008, its saved content). Horizon steps 1–3 and 5–14 passed; step 4, step 13's sizes, Save/Restore RAM and step 14's 16×512K not run. CorComp steps 1–12 passed (step 3 took 84 s, step 4 168 s; 256K and Horizon >1200/>1600 variants too); v2.42 512K and SD.6 not run.

Run 2026-12-23: Horizon steps 15–19 passed. Step 15's operations also ran on the Geneve (phoenix, dual and unsplit) and in MAME; see **Split** in `docs/memory-cards.md`.
