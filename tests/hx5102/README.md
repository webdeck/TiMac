# HX5102 Hexbus drive

`docs/hx5102.md`. Launch with `-MCPServer YES -AutomationMenu YES`, with `ti99_8.zip`, `ti99_speech.zip` and `ti_hx5102.zip` in the ROMs folder. Console TI-99/8, disk controller HX5102 Hexbus Drive. Use copies of disks. After `NEW`, wait 2 s before typing.

1. `tools/hx5102-check/run.sh <folder with the ROMs>` prints `8272A OK` and `HX5102 OK`.
2. In Extended BASIC II, `SAVE DSK1.HI`, `NEW`, `OLD DSK1.HI`, `LIST`: the program is back. On a fresh disk the image is the same, byte for byte, as after the same steps in MAME (`mame ti99_8 -hexbus hx5102 -flop1 x.dsk`).
3. Write 60 records to `DSK1.DATA`, read them through `HEXBUS.101.DATA`, then delete the file.
4. SAVE and OLD on blank 16- and 18-sector double-density disks.
5. A folder as DSK2: SAVE and OLD work, and the program appears in the folder.
6. Save a state while a program is writing or reading a file, let it finish, restore: it finishes again with the same result.
7. A state saved without the drive still opens.
8. Settings > Disks says the drive isn't connected on the Geneve and the SGCPU, and on a TI-99/4A without `hexbus-4a-dsr.bin`; those consoles still start. Choose the Geneve and the HFDC: MDOS boots.
9. Time an empty `FOR` loop of 2,000 and of 4,000 in Extended BASIC II: the difference (3.95 s) is the same with the drive and without it. A single run also counts the maximum-speed stretch after typed input, which is slower with the drive.

## TI-99/4A Hexbus Interface

Console TI-99/4A, HX5102, `hexbus-4a-dsr.bin` in the ROMs folder, Extended BASIC. Turn off Emulator > Pause When Inactive, or `resume` after each `open`.

1. `cru` `state` lists Hexbus Interface at >1700, and >8379 grows by 60 a second at the title screen.
2. `SAVE DSK1.HI`, `NEW`, `OLD DSK1.HI`, `LIST`, `RUN`; then `OLD HEXBUS.101.HI`: the program is back each time.
3. DIS/VAR 80: write 40 records, append one, read all 41. INT/FIX 20 RELATIVE: write records 0–20, read 13 and 2.
4. `SAVE DSK1.FIVE,MERGE`, `NEW`, `MERGE DSK1.FIVE`. `CALL FILES(1)` is accepted. `DELETE "DSK1.HI"`, then `OLD DSK1.HI` gives I/O ERROR 07. A drive with no disk, and `HEXBUS.105.X`, give 06.
5. Disk Manager 3 (cartridge): catalog DSK1; rename a file, protect it, catalog again; initialize DSK2 double-sided, double-density (about 6 minutes, most of it the verify); copy a file to it.
6. Save a state while a program writes a file, let it finish, restore: it finishes again.
7. With disks in DSK1–DSK4: SAVE and OLD on DSK3 and DSK4, then a file open on each at once.
8. Open a disk Disk Manager 3 has initialized double-density: it opens, and saves back unchanged (`tools/hx5102-check` has it too).
9. HFDC on the TI-99/4A, with step 8's disk (16 sectors a track, 40 in its volume record): SAVE gives I/O ERROR 66. Then insert a good disk without a reset: SAVE under another name works, and so does OLD. (The failed name gives 62 until a reset; that's the card's software.)
10. Slave mode and service requests need a scripted device on the bus (see `docs/hx5102.md`, **Limits**).

Last run: 2026-12-24, passed.
