# GRAM Kracker test

Needs `ti99_gkracker.zip` in the ROMs folder and `extended_basic.rpk` in `carts/`. Neither may be committed.

Last run: 2026-12-10, passed (steps 1–15).

## Setup

Launch with `-MCPServer YES -AutomationMenu YES`, then `open -g -a <app> carts`. Remove any cartridge (`remove_cartridge`). Start from a cleared GK: `gramkracker` `clear`, then switches at defaults (1 Normal, 2 Op Sys, 3 TI BASIC, 4 W/P, 5 Loader On).

## Steps

1. `gramkracker` `fit` `enabled: true`; `state` shows `Fitted` and no "no loader ROM".
2. `type` two spaces (the first may land in the reset). `screenshot`: the menu lists `1 FOR GRAM KRACKER`, then `GROM 3 OK` … `OPTION GRAMS OK` (MAME's default GRAM), no TI BASIC.
3. `type` `1{READY}`: the GRAM KRACKER loader menu (Load Module … Edit Memory).
4. `type` `3{READY}` (Init Module Space). It asks for bank 1, bank 2, then write protect: `set` switch 4 to 0, `type` space; 2, space; 1, space. `peek` grom `6000`: all 00.
5. `open` `extended_basic.rpk`; `set` switch 5 to 1, switch 4 to 0; `reset`; two spaces: the menu shows TI BASIC and TI EXTENDED BASIC (pass-through).
6. `type` `2{READY}CALL INIT::CALL LOAD(28672,1,2,3)` + ENTER; `remove_cartridge`; `peek` cpu `7000`: nonzero bytes (bank 1). `set` switch 4 to 2: `7000` reads 00. Switch 4 to 1 (W/P, page 1): the bank 1 bytes again.
7. `pause`, `save_state` `gk-test`, `gramkracker` `clear`, `peek` `7000` (00), `load_state` `gk-test`, `peek`: the bytes are back. Delete `carts/gk-test.tistate`.
8. `quit`, relaunch: `peek` `7000` still shows them (nvram file). `set` switch 2 to 0: `peek` grom `0000` is 00s; switch 2 to 1: `AA 02 …` (console GROM 0).
9. Disk round trip. Make a blank 360K V9T9 image in `carts/` (VIB with 720 sectors, 9/track, 40 tracks, 2 sides, sectors 0–1 used) and `open` it; `set` switch 5 to 0; `open` `extended_basic.rpk`. Two spaces, `1{READY}2{READY}`, space at "Restore write protect", `DSK1.XB{ENTER}{READY}`: the disk holds `XB` … `XB6`, 33 sectors each. `remove_cartridge`, `clear`, then two spaces, `1{READY}1{READY}`, `DSK1.XB{ENTER}{READY}`, and follow the prompts with switch 4 (Bank 2, Bank 1, then W/P). `set` switch 5 to 1, `reset`, two spaces: TI EXTENDED BASIC is listed; `2{READY}`, a FOR loop printing `SUM 42` runs.
10. Save Console. Fresh blank disk in DSK1, no cartridge, switch 5 Loader On. Two spaces, `1`, `4` (Load/Save Console), `3`, `4`, `5` (select GROM 0–2), `2` (Save), then `DSK1.G0`, `DSK1.G1`, `DSK1.G2` with ENTER (use `{WAIT 1000}`s, not `{READY}`). At "Enable Groms/Grams" `set` switch 5 to 1, then press space (see the note in `docs/gramkracker.md`: type a space with `wait: false`, then Edit > Stop Pasting). `wait_for_text` `Restore` (about 20 s), `set` switch 5 to 0, press space the same way: the loader's console menu comes back (before the prefetch fix it crashed here with a stuck tone). The disk holds `G0`–`G2`, 33 sectors each; `G1`'s data (after the 6-byte header) starts with console GROM 1's `AA 02 01 00`.
11. Load Console (after step 10). `clear`, then two spaces, `1`, `4`, `3`, `4`, `5`, `1` (Load), `DSK1.G0`, `DSK1.G1`, `DSK1.G2` with ENTER. At "Enable Groms/Grams" `set` switch 2 to 0, 3 to 0, 4 to 0 (W/P write-protects GRAM 0) and 5 to 1, then press space as in step 10. `wait_for_text` `Restore`: `peek` grom `0000`, `2000` show `AA 02 00`, `AA 02 01`. Set 2 to 1, 3 to 1, 4 to 1, 5 to 0, press space: the console menu comes back. Then boot from GRAM: switches 2 and 3 to 0, 5 to 1, `pause`, `poke` grom `04A7` `47 52 41 4D`, `reset`, `resume`: the title reads `GRAM COMPUTER`, and with switch 2 at 1 `peek` grom `04A7` still reads `HOME` (the console's GROM is untouched). With switch 2 back at 0, TI BASIC runs `10 PRINT "SUM";6*7` (`SUM 42`).
12. Settings (computer use, Settings > GRAM Kracker): GRAM Kracker Off resets to `HOME COMPUTER` and hides the switches; On brings them back with GRAM kept. Switch 2 Op Sys and 3 TI BASIC by click; Clear GRAM… resets: `peek` grom `6000` shows `AA 01 01 … 60 20` (the self-test menu) and GRAM 0 is 00s.
13. Missing loader: a ROMs folder with only `ti99_4a.zip` (e.g. a git-ignored `roms/nogk/`, chosen with Settings > ROMs > Choose Folder… after `open -a <app> roms/nogk`). `state` says "no loader ROM"; Loader On still shows TI BASIC and no GRAM KRACKER entry; the Loader picker is grayed out. Choose `roms/` again and reopen `carts`.
14. With the Grommy2 (Settings, On 0.7.91): switch 2 Op Sys reads the Grommy2's `AA 02 00` at grom `0000`, GRAM 0 reads the GK's; the loader menu still opens. Turn the Grommy2 off.
15. Boards in the slot: no cartridge, `poke` grom `A000` `47 4B 35`; Emulator > Insert FinalGROM99: grom `6000` is the card's (`… 60 10`), `A000` still `GK5`; the menu lists GRAM KRACKER and FINALGROM 99, and Alpiner (GAMES, G) starts. With the GK removed, Alpiner starts too. `strangecart` `insert`, `select` 8: Parsec starts; switch 2 at GRAM 0 reads the GK's GROM 0, at Op Sys `AA 02`. GROM Explorer (paused, switch 2 GRAM 0, Back/Forward to reload): typing a row into >0000 writes GK GRAM 0; with switch 2 at Op Sys grom `0000` is still `AA 02`.
