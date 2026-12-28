# P-Code card

Needs `ti99_pcode.zip` in the ROMs folder and TI p-System disks (EDT-FIL, COMPILER). Work on copies: compiling writes to them. None of these files is committed.

Last run: 2026-12-25, passed on both branches (step 12, Quick Look, on `geneve`).

Launch with `-MCPServer YES -AutomationMenu YES -DiskController tiFDC -TIPICRUAddress 4608`, then `open -g -a <app> <folder with the copies>` and `open` EDT-FIL in DSK1 and COMPILER in DSK2. Keep `-TIPICRUAddress 4608` on every relaunch: with the TIPI at >1000 it answers DSK1 first and the p-System says it can't find SYSTEM.FILER. The p-System reads keys itself and drops fast ones: `type` with `key_ms` 150–300, a key at a time. Make step 9's edits with the card off (Disk Explorer).

1. `tools/pcode-check/run.sh <images>`: `All checks passed`.
2. `pcode` `set` `enabled: true`, or Settings > Emulator > P-Code card: `wait_for_text` `Command:`, then the welcome with the volume's name.
3. `type` `F`, then `L`, then `#4:{ENTER}`: the Filer lists the same files, blocks and dates as the Disk Explorer's Catalog.
4. Repeat 2-3 with `-DiskController` `corcomp`, `corcompRevA`, `myarcDDCC` and `hfdc`.
5. `E`, wait for `No workfile, File (<ret> for none)?` (about 10 seconds; a key before it is lost), ENTER, `I`, type a small Pascal program, CTRL-C, `Q`, `U`, then `R`: it compiles and prints its result.
6. `E`, `pause`, `save_state`, quit, launch, `pause`, `load_state`: `pcode` shows the same instruction and registers. `resume`; `Q` then `E` leaves the Editor.
7. `H`: the TI title screen.
8. `pause` during start-up, then `pcode` `step` a few times: pushes and pops move SP by 2 and change the top of stack, and jumps land on the address shown.
9. Disk Explorer: View Contents on a text file and a code file. New Directory, Protect and Export as TIFILES stay disabled. Paused, Import Files… a `.pas` file (automation File names), Rename MODRS232.CODE to `serial.code` (stored as SERIAL.CODE), then Delete it ("Its 3 blocks are freed"). Turn the card on: the Filer's `L#4:` lists HELLO.TEXT with its blocks and today's date and no SERIAL.CODE; `E` with HELLO shows the source, tabs as 8 spaces.
10. Memory Explorer, source P-Code GROM: Disassembly pages by instruction, from odd addresses too; Hex goes back to an even one.
11. With `-TIPICRUAddress 7936`, or `-HorizonEnabled YES -HorizonCRUBase 7936`, `set` is refused and names both cards.
12. Quick Look on a p-System image in the Finder: volume, files, blocks, types and dates. Finder uses the copy of TiMac in Applications when there is one (`ps ax | grep TIFilePreview` shows which ran). To test a build without replacing it, copy the app, give the app and extension their own bundle IDs and one exported file type (for example `.psystest`), sign both, register with `lsregister -f` and `pluginkit -a`, and rename a disk image. Unregister and delete the copy afterwards.
13. Card off: the TI title screen, Extended BASIC and Parsec run. An older `.tistate` loads.
14. Launch without `-AutomationMenu`. Settings > Emulator > P-Code card asks "Turn on the P-Code card? It starts the p-System."; Cancel leaves it off, Reset boots the p-System. Turning it off asks "Turn off the P-Code card?"; Reset gives the TI title screen.
15. With the card on, choose a ROMs folder that has the other zips but not `ti99_pcode.zip` (and no `ti99_complete.zip`): the TI title screen, the switch grayed out and unchecked, its caption naming the zip, and `set` refused. Choosing `library/roms/` again brings the card back.
16. `breakpoints` `set` with kind 18 (p-Code PC), address 21042 (>5232, FILEOPS procedure 4) and bank 2; then compile: it stops with `p-Code PC reached >5232 in P-Code GROM`. With bank 1 it doesn't stop.
17. From there, `pcode` `step_over` at each call: it comes back in the same procedure, R9 unchanged, at the instruction after the call. A call can take longer than the tool's 5 seconds (wait for `Running false`), and the p-System may have moved the segment: compare the offset in it, not the address. `step` enters the procedure instead.
18. Kind 19 (P-Code GROM read) at >5232 stops; kind 5 (GROM read) at the same address doesn't.
19. `⇧⌘P` opens the p-Code Explorer. Step Over is enabled only at the fetch of a call.

`load_state` replaces the app's saved settings: save a state of your own first, and load it at the end.
