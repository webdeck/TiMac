# Favorites

Last run: 2026-12-24, passed; steps 7 and 8 on 2026-12-25, on both branches; steps 9 and 10 on 2026-12-25, on `geneve`.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `carts` granted.

1. With Extended BASIC and 32K, `favorites` `add` `XB`. With `parsec.rpk` and `ramdisk` `sams16`, `add` `Parsec`. `apply` each in turn. Expected: running from the title screen with that cartridge and memory (`ramdisk`); `state` VDP and console too, when a third favorite uses the TI-99/4.
2. `duplicate`, `rename`, `move` to each end, `remove`. Expected: the list follows; a taken name gets a number.
3. `export`, `import`, and `open` the file. Expected: the setup is switched to. A junk file, a missing file and a wrong name give errors.
4. Insert a copy of a cartridge, `add`, delete the copy, insert another, `apply`. Expected: `… is missing, so no cartridge is inserted.`
5. `menu` Favorites > Add Current Setup…, `alert` `press` Add with `text`. Then Manage Favorites…: `ui` `select` a row, drag rows by their handles (computer use), Duplicate and Remove….
6. Quit. `open -g -a <test TiMac.app> <file>.tifavorite --args -MCPServer YES` (no automation). Expected: an alert with the setup; Cancel changes nothing, Add to Favorites adds it, Switch switches.
7. Two favorites with different TIPI, FinalGROM 99 and SCD1 folders, one with the GRAM Kracker fitted and IR Handsets on the joystick port. With Settings open on TIPI, Cartridges and Joysticks in turn, `apply` each. Expected: the open tab shows the new setup at once. With the joystick port shown, `mbx` `set` and `handsets` `set` move it too.
8. Saved states share the code. StrangeCart in (Settings > Cartridges), two setups as in step 7, also with different flash images (`flash_image-bad-apple.bin`, `test_sysgrom.bin`): `save_state` each, then `load_state` each over the other with each tab open. Expected: the tab, and `strangecart`'s images and SCD1 folder, are the loaded state's. After each, TI BASIC `SAVE SCD1.NAME` writes to that folder.
9. GenMod with boot ROM PFM 512, the built-in TIPI at >1800 and no disk controller, saved as a favorite; select it in Manage Favorites…. Expected: Geneve 9640 GenMod, PFM 512, V9938, 512K and MEMEX 2 MB, `Built in, CRU >1800`; no cartridge or drives.
10. Quick Look in Finder (**Testing a Quick Look change** in `docs/disks.md`) on an exported favorite with a 40-column screen, and one with 80 columns. Expected: the description of step 9, and the whole picture, 552 points wide both times, with no scroll bar.
