# Thermal Printer

Last run: 2026-12-19, in TiMac Test with the MCP server (`-MCPServer YES -AutomationMenu YES`). All steps passed.

Setup: `ti99_thermal.zip` in the ROMs folder (it's in `ti99_complete.zip`). Grant `carts` and an output folder (`open -g -a <app> <folder>`).

1. `thermal` `set` `attached` true, `pdf_folder` the output folder, `idle_seconds` 3. `state` shows it attached at >1800 (the console resets).
2. Extended BASIC, a two-line program, `LIST "TP"`. `state` shows the job growing and the paper row rising. About 3 s after it finishes, a `TiMac Print <date>.pdf` appears: one Letter page with the listing at true size, starting ½ in down, centered, 32 characters a line. MAME 0.289 (`mame ti99_4a -ioport thermal -cart extended_basic.rpk`, the same keys) prints the same lines with the same wrap.
3. Window > Thermal Printer (`open_window` `thermalPrinter`) shows the output folder and idle seconds that MCP set, and the last job. Quit and relaunch: the settings stay.
4. `OPEN #1:"TP"` alone gives `I/O ERROR 03` (MAME too). With `OPEN #1:"TP",OUTPUT`, three `PRINT #1` lines and `CLOSE #1`, then **Print Now** (idle 60 s), a PDF holds the three lines.
5. Run it again and press **Discard Job**: `state` says `last: discarded`, `print` says "Nothing to print", and no new PDF is written.
6. Paper feed:
   - `feed` `seconds` 2 advances the paper through the DSR's interrupt routine.
   - The window's **Paper Feed** button (`ui press`) feeds too.
   - **End** in the emulator window (computer-use `app_key` `end`) feeds a few rows.
   - BASIC still answers afterwards, and `cru` shows no INT line stuck.
   - At the title screen, >8379 grows about 60 a second before and after feeding. At the XB prompt it doesn't: XB resets it.
7. Heat monoflop: pause, `cru set` >1802 1 (trigger) and >1830 1 (column 8): `state` shows heat on and U6 >01. `step` 4×1000: heat off and U6 >00. `cru set` >1830 1 again: U6 stays >00.
8. `save_state`, `load_state`: `state` shows the same paper row, and printing works after `resume`.
9. A-Maze-Ing (`library/carts/GAMES/MAZE/a-maze-ing.rpk`): two players' game, two lightning, smart, pouncing cats at high frequency. Hold joystick Down until a cat catches the mouse, then `{FCTN+P}`: a PDF holds the maze and the time.
10. Settings > ROMs, Choose Folder… with a folder whose `ti99_thermal.zip` is missing (a copy of `ti99_complete.zip` with it deleted): the Settings switch is disabled and its caption names the zip, and `set` `attached` is refused. Choose the real ROMs folder again: the printer is attached as before.
11. `set` `printer` `WebDeck`: a `LIST "TP"` job prints one page on WebDeck with no dialog (`lpstat -W completed -o WebDeck`). Set `printer` "" afterwards. On 2026-12-19, after the margins were added, a `MARK` job (WebDeck-7284) and a 70-line FX-80 `PIO` job (WebDeck-7285, 2 pages) printed with the ½ in margins intact on paper. On 2026-12-25 on `main`, a 6-line listing (WebDeck-7298) printed on one page with no dialog, and the paper matched the PDF from `pages`.
12. A feed held during `OLD DSK1.NOSUCHFILE` (HFDC busy): the disk error appears normally and the paper fed.
13. Window > Thermal Printer (`menu` `choose`) opens the window after `close_window` `thermalPrinter`.
14. A job longer than 10 in: idle 60 s, print one line (`OPEN #1:"TP",OUTPUT`, `PRINT #1:"MARK"`), `feed` 40 s (about 22 rows a second), print it again, then `pages` with `pdf` and `print`. Both PDFs have 2 Letter pages. Measured with PDFKit (2026-12-19, after the margins), page 1's MARK starts 36 pt down, the second is on page 2, and 720 rows (10 in) fill page 1 at true size; the strip is centered (x 241 pt).
