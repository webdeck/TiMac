# BwG Disk Controller

SNUG's BwG (`docs/disks.md`). Launch with `-MCPServer YES -AutomationMenu YES`, grant a git-ignored folder, and use copies of blank images in it, never your own disks. Needs `ti99_bwg.zip`. Choose Settings > Disks > BwG Disk Controller.

## 1. Files

1. Blank 40-track DSDD in DSK1. Extended BASIC: `CALL FILES(3)`, `NEW`, then write 40 DIS/VAR lines to `DSK1.TEXT`, six records backwards to `DSK1.REL` (RELATIVE, INTERNAL, FIXED 64), read both back, and `SAVE DSK1.PROG`. Expected: every value reads back, and `OLD DSK1.PROG` lists the program.
2. The same in MAME (`mame ti99_4a -ioport peb -ioport:peb:slot2 32kmem -ioport:peb:slot8 bwg -flop1 <copy>`). Expected: the images differ only in bytes 21 and 25 of the three descriptor records (the files' times).
3. SSSD, 80-track DSSD and 80-track DSDD blanks in DSK1–DSK3: `SAVE`, `NEW`, `OLD`, `RUN` on each. Expected: all work. A high-density disk in DSK4 gives `* I/O ERROR 06` on `OLD` and `66` on `SAVE`.

## 2. Format

Disk Manager 2 > Disk Commands > Initialize New Disk: DSK1, 40 tracks, not single-sided, not single-density. Verifying takes about three minutes (seconds at Emulator > Speed > Maximum). Expected: `AVAILABLE=1438 USED= 0`, `COMMAND COMPLETED`.

## 3. DIP switches and clock

1. Show date and time, then reset. Expected: `BWG - DC` and the right weekday (in German: `DO` is Thursday), date and time on the title screen. MAME shows the next weekday.
2. Drives DSK1–DSK2, then reset. Expected: `cru` `state` shows other values for the card's bits 6 and 7.

## 4. With other parts

1. Save a state between two `LINPUT`s from an open file, read on, load the state, read on again. Expected: the same line both times.
2. A Mac folder in DSK3: open one of its files (`DSK3.NOTE/txt`), then add a file to the folder. Expected: it appears in the catalog only after the TI file is closed or the console is reset.
3. CF7+ with a card at CRU >1000: the console starts and both cards' devices work. (With no card in it, the CF7+ waits in its own DSR with any disk controller.)
