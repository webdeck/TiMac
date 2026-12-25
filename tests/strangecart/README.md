# StrangeCart

Needs `firmware-2024-12-31.bin` (github.com/Speccery/StrangeCart-Doc `firmware/`) in the ROMs folder, and for steps 5–6 `flash_image-bad-apple.bin` from the same repository. Launch with `-MCPServer YES -AutomationMenu YES`.

1. Cartridges > Insert StrangeCart (`menu`; it clears the flash image, which the MCP `insert` keeps), then `strangecart`: images 0–6 from the firmware, `*0 MM Strange`.
2. `type` `" {READY}"`: the menu lists TI BASIC, SELECT PARSEC, STRANGECART DIAG, EASY BUG, STRANGE MEM.
3. `type` `"1{READY}"`, then `CALL CARTS`, `10 PRINT "HELLO SC"`, `SAVE SCD1.TEST`, `NEW`, `CALL SCDIR`, `OLD SCD1.TEST`, `LIST`: the cart list, `TEST 00 25`, and the line back.
4. With the Grommy2 off (Settings > Emulator), `CALL GRAM(256)` then `PRINT 7*6`: 42. Pause, `peek` grom >2800 (>07), `poke` grom >2800 `EE` (patches the console GROM), `peek` again: still >07, so reads come from the GRAM copy. Poke >07 back. With the Grommy2 on, it answers >0000–>5FFF first and CALL GRAM changes nothing; BASIC keeps running.
5. `CALL CARTS(3)`: the console resets; the menu offers GROMMY2 CONFIG; `strangecart` shows `*3`.
6. Settings > Cartridges, StrangeCart > Choose… the flash image (File names in the Automation panel): images 7–18 follow. Select 11 (Extended BASIC): `2{READY}`, a program with `PRINT` and `CALL SOUND` runs. Select 12 (Zaxxon): the game's screen after `2`.
7. In image 0's TI BASIC, `CALL LOAD(28928,42)`; select image 3, quit, relaunch, select image 0: `peek` >7100 shows >2A. Likewise select image 1 (RAM at >6000), pause, set >6020 to `5A A5` in the Module Explorer, resume, select 3, relaunch, select 1: `peek` >6020 shows `5A A5`.
8. `save_state` with image 11, select another, `load_state`: image 11 again. Quit and relaunch: the StrangeCart and image 11 come back.

GRAM writes, with the Grommy2 off. TI BASIC can't write the GROM port (GPL's own program counter is the GROM address), so a routine at >A000 runs once from the user interrupt hook: `poke` >A000 `04E0 83C4 04C0 04C1 D020 9802 D060 9802 0981 A001 0600 0202 3F00 D802 9C02 06C2 D802 9C02 0202 5AA5 D802 9C00 06C2 D802 9C00 D800 9C02 06C0 D800 9C02 045B` (clears the hook, saves the GROM address, writes >5A >A5 at the address in the `LI R2` word at >A018, restores the address), then `poke` >83C4 `A000` while paused and resume.
- After `CALL GRAM(258)`: >3F00 (GROM 1) becomes `5A A5`; with >A018 = `1F00` (GROM 0, not in the mask) it stays `FF FF`.
- After `CALL GRAM(8)`: >7FC0 (cartridge GROM 3) becomes `5A A5`. Selecting the image again restores it.

Also: `OLD SCD1.NOPE` gives `* I/O ERROR 57`; a 30-line program (2,348 bytes, 19 blocks) saves, reloads and runs; `DELETE "SCD1.TEST"` removes it from `CALL SCDIR`; `CALL CARTS(99)` resets with the image unchanged.

More checks:
- System GROM: with the Grommy2 off, an image with only a system GROM payload (made with `flash_creator` from GROM 0–2, with `HOME COMPUTER` in GROM 0 changed to `SYSGROM  TEST`) shows `SYSGROM  TEST` on the title screen; selecting image 0 brings back `HOME COMPUTER`.
- `remove_cartridge`, `quit`, relaunch: `strangecart` says Not inserted and the stock title screen shows.
- Force Command (banked, 128K) and Bad Apple (4.6 MB) start from the flash image.

Tested 2026-12-07: all pass. Not yet tested: the Settings picker, Clear and Choose Folder… clicked by hand, and Insert with no images (the alert). `CALL DIR` is `* INCORRECT STATEMENT` with the 2024 firmware (it's `CALL SCDIR`).

Run 2026-12-18 (TiMac Test build, MCP tools): steps 1–8, the GRAM writes, OLD SCD1.NOPE, DELETE, CALL CARTS(99), Force Command, Bad Apple and remove/relaunch passed; the system-GROM image (needs flash_creator) not run.

ROMs tab (Settings > ROMs, run 2026-12-25): with the firmware in the folder its row is green, with `e232bcd0 (2024-12-31)`, and each ROM set found shows its SHA1s. Choose a folder with a changed byte in `ti99_speech.zip`'s `cd2325a.vsm` and in the MBX ROM, and a byte added to the firmware: each row is red with "SHA1 not accepted" and the first 8 digits found (the firmware's adds "Its images are used anyway"). A `firmware-*.bin` of junk says it has no StrangeCart images; no firmware says "Not found".
