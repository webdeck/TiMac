# HX5102 Hexbus drive

`docs/hx5102.md`. Launch with `-MCPServer YES -AutomationMenu YES`, with `ti99_8.zip`, `ti99_speech.zip` and `ti_hx5102.zip` in the ROMs folder. Console TI-99/8, disk controller HX5102 Hexbus Drive. Use copies of disks. After `NEW`, wait 2 s before typing.

1. `tools/hx5102-check/run.sh <folder with the ROMs>` prints `8272A OK` and `HX5102 OK`.
2. In Extended BASIC II, `SAVE DSK1.HI`, `NEW`, `OLD DSK1.HI`, `LIST`: the program is back. On a fresh disk the image is the same, byte for byte, as after the same steps in MAME (`mame ti99_8 -hexbus hx5102 -flop1 x.dsk`).
3. Write 60 records to `DSK1.DATA`, read them through `HEXBUS.101.DATA`, then delete the file.
4. SAVE and OLD on blank 16- and 18-sector double-density disks.
5. A folder as DSK2: SAVE and OLD work, and the program appears in the folder.
6. Save a state while a program is writing or reading a file, let it finish, restore: it finishes again with the same result.
7. A state saved without the drive still opens.
8. Choose the TI-99/4A: Settings > Disks says the drive isn't connected, and the console starts. Choose the Geneve and the HFDC: MDOS boots.
9. With no other load, 2 s of emulated time takes 2 s with the drive fitted and without it.

Last run: 2026-12-24, passed. Not run: DSK3 and DSK4.
