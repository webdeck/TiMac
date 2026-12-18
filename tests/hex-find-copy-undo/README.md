# Hex dump Find, Copy/Paste and Undo test

Find/Replace, Copy/Paste (hex and ASCII) and Undo/Redo in the hex dumps; see **Hex dump editing** in `docs/ui.md`. Last run 2026-12-11: all steps passed except SAMS Page and the VDP Explorer's F18A Memory tab, which weren't run.

The Edit menu's Find, Undo/Redo and Copy/Paste items act on the focused window and dump, so TiMac must be the active app, and hex rows aren't accessibility elements: clicking a word and typing into a row still need full-screen control. Where TiMac is in front, the MCP tools do the rest: `menu` `choose` for the menu items, `ui` `set` on the Find bar's fields (Return included; `submit` false for Replace) and `ui` `press` for Replace and Replace All (checked 2026-12-18: Find moved to >A010 and Replace All wrote `11 22 33 44`), and `pasteboard` `get`/`set` for the clipboard (save and restore the user's clipboard around the test).

## Steps

1. Build the `TiMac` scheme and launch with `-MCPServer YES -AutomationMenu YES`. `pause`, then `poke` `A010` `DE AD BE EF` and `B801` `DE AD BE EF 00 0D 7F 80 FF`. `open_window` `memoryExplorer`.
2. Edit > Find > Find Hex… (⌘F): the Find bar opens with the keyboard in its field. Type `DE AD BE EF`, Return: the view moves to >A010 and DEAD BEEF is highlighted in hex and ASCII. ⌘G: >B801 (an odd address in this word view: three words highlighted). ⌘G again wraps to >A010.
3. Type `11223344` in Replace (Replace and Replace All enable). Replace All: "2 replaced.", `peek` shows `11 22 33 44` at both. Edit > Undo Replace All: both are `DE AD BE EF` again; Edit > Redo Replace All: `11 22 33 44` again.
4. `resume`, `pause`: Edit shows plain Undo (the history ended).
5. Click a word of row >B800, type `1234`, Return: `peek` shows it written. ⌘Z: the old bytes are back.
6. Find `DEADBEEF000D7F80FF`, ⌥⌘C: the clipboard is those 9 bytes as Latin-1 text. Click a word at >B820, ⌥⌘V: `peek` shows the same 9 bytes, >00 >0D >7F >80 >FF included.
7. Click word 3 of row >B810, Shift-click word 1 of row >B830: >B816–>B833 highlighted across three rows. ⌘C copies 30 bytes as `FF 00 …`.
8. Clipboard `11 22 33 44 55 66`; select the last word of row >B800, ⌘V: >B80E–>B813 written across the row boundary and selected. Clipboard `Aé`, ⌥⌘V: `41 E9`. Clipboard `X€`, ⌥⌘V: a beep, nothing written.
9. `resume`; ⌘G finds and highlights while running; clicking a word selects it and ⌘C copies it; ⌘V and Replace do nothing. Rows don't move between paused and running.
10. Disk Explorer, Sectors tab, on a copy of a disk image in DSK1: ⌥⌘F `DSK` finds sector 0 >0D. Replace `XYZ`, Replace All: "31 replaced.", sector 0 then decodes as "No TI-99 file system found". ⌘Z: the volume block decodes again, and Find `XYZ` says "Not found.". Typing a byte into a row shows "Sector 0 written."; ⌘Z puts it back.
11. GROM Explorer: ⌥⌘F `TEXAS` finds >0495. VDP Explorer, VRAM tab: ⌘F `20 01` finds it.
12. `open` `mini_memory.rpk`, `pause`, Module Explorer, RAM bank: select >7010, clipboard `CA FE F0 0D`, ⌘V: `peek` `7010` shows it. ⌘Z: zeros again.
13. Find bar: ⌥⌘F, type `hello`; ⌘F, type `de ad,zz`: the hex field shows `DEAD`. ⌘G twice: the second says "Wrapped to the start." (in blue). ⌥⌘F again: the field still holds `hello`.
14. Memory Explorer, Disassembly at >0000: the menu reads Find…; ⌘F `rtwp`, ⌘G: >003E highlighted; ⌘G: the view moves to >0ABE (Back enabled); ⇧⌘G: back to >003E. Module Explorer (Mini Memory ROM bank), Disassembly: ⌘F `blwp`, ⌘G moves to >61F4.
15. Disk Explorer, Track tab: ⌥⌘F `DSK` highlights `44 53 4B` in the field data (no Replace row). Raw Track, ⌘F `a1a1a1fb`, ⌘G twice: the second data mark, orange and highlighted, scrolled into view.
16. Catalog: ⌘F `s`, ⇧⌘G: "Wrapped to the end.", the last file selected and scrolled to; `int/var` says "Not found.". Log: `sector 1` highlights its line.
17. Sound Explorer Log (`sound` `record`, two `set`s): ⌥⌘F `atten` selects row 3; `period`, Return then ⇧⌘G: row 2, "Wrapped to the end.". Speech Explorer: Log (after `speak` `hello`) ⌥⌘F `stop` selects Frame stop. ⌥⇧⌘G opens the GROM Explorer.

