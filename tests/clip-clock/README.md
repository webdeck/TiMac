# CLIP and CLOCK devices

Last run: 2026-12-24, passed on the TI-99/4A.

These tests replace the Mac clipboard. `pasteboard` `get` returns only text, so rich content can't be put back: copy something plain first.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `extended_basic.rpk`, Settings > Emulator > Clipboard and clock devices on. `cru` should list `CLIP and CLOCK`.

1. `pasteboard` `set` to four lines: one with curly quotes, one of 95 characters. Read with `OPEN #1:"CLIP",INPUT`, `LINPUT` and `EOF(1)`. Expected: straight quotes; the long line as 80 and 15 characters; `EOF` ends the loop.
2. `OUTPUT` three records: the clipboard has three lines. `APPEND` one to `no newline`: `no newline`, then the record on its own line. `CLIP.NOCR`: `ABCD`, no line ends.
3. `LIST "CLIP"`, then `LIST "CLIP.":10-10`. Expected: the listing, after a blank line that BASIC sends.
4. `OPEN #1:"CLOCK"`, `INPUT #1:A$,B$,C$`. Expected: weekday, `MM/DD/YY`, `HH:MM:SS`, matching the Mac. `PRINT #1` gives I/O ERROR 31.
5. `INTERNAL` gives I/O ERROR 02, `SAVE CLIP` 63, reading an empty clipboard an I/O error with `EOF(1)` 1.
6. `save_state` with a CLIP file open for `UPDATE` after one record, reset, `load_state`. Expected: the next `INPUT` reads the second record, `PRINT` replaces the third, and `CLOSE` updates the clipboard.
7. TI BASIC: steps 1, 3 and 4 (`CLOCK` opened `FIXED`).
8. Steps 2 to 4 at Emulator > Speed 4× and Maximum, a few times each. Expected: the same. (Until 2026-12-24 the card read a copy of VDP RAM refreshed once a frame, so these gave FILE ERROR, no data or an unchanged clipboard at random.)
