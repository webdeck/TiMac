# MCP window, menu, alert and pasteboard tools

Covers the `ui`, `menu`, `alert` and `pasteboard` tools, `type`'s `key_ms` and `stop`, and the `rows`, `lines` and `region` options (`docs/mcp.md`). Use the test build (`tools/build-test-app.sh`), so Settings changes stay out of the normal app's.

Last run: 2026-12-18, all steps passed.

## Steps

1. Launch the test app with `-MCPServer YES -AutomationMenu YES`; `open -g -a <test app> library/carts`; `open` `extended_basic.rpk`; `type` `" 2{READY}"`.
2. `menu` with no arguments, then `{"path":"Edit"}`.
   - Expected: the top-level menus with `>`; Edit's items with shortcuts (Paste ASCII `⌥⌘V`).
3. `type` `{"text":"PRINT \"ABCDEFGHIJKLMNOPQRSTUVWXYZ\"","key_ms":100,"wait":false}`; after 1.5 s, `menu` `{"path":"Edit"}`, then `{"action":"choose","path":"Edit > Stop Pasting"}`.
   - Expected: letters appear about 5 a second; Edit lists `Stop Pasting  ⌘.`; after choosing it, `state` `{"lines":["Pasting"]}` shows `Pasting false` and `read_screen` `{"rows":"24"}` shows only part of the line.
4. Save the clipboard (`pbpaste`). `pasteboard` `{"action":"set","text":"PRINT 99"}`, `pasteboard`, then `menu` choose `Edit > Paste to TI Keyboard`. Restore the clipboard (`pbcopy`).
   - Expected: `Types: public.utf8-plain-text…` and `PRINT 99`; the line is typed on the TI.
5. `open_window` settings, tab GRAM Kracker; `ui` `{"window":"settings"}`.
   - Expected: the On/Off radio buttons with values, the toolbar's tab buttons, the title bar buttons as `Button(CloseButton)` and so on. `press` `{"label":"On","role":"RadioButton"}` fits the GRAM Kracker (`gramkracker` says Fitted); press Off again.
6. Copy a disk image into a scratch folder, `open -g -a <test app> <folder>`, `open` it, `open_window` diskExplorer, `pause`. `ui` `{"window":"diskExplorer","filter":"Row"}`.
   - Expected: one `Row "NAME | size | type | FDR | sectors"` line per catalog entry.
7. `ui` `{"window":"diskExplorer","action":"select","label":"<a file>","role":"Row"}`, then `press` `{"label":"Rename"}`, then `alert`.
   - Expected: `Row [selected]`; Rename… enabled; the press replies with "An alert is open"; `alert` reads `Rename the file DSK1.<file>`, `Field: "<file>"`, `Button: Cancel`, `Button: Rename`.
8. `alert` `{"action":"press","button":"Rename","text":"NEWNAME"}`; select it and press Delete…; `alert`; `alert` `{"action":"press","button":"cancel"}`.
   - Expected: the catalog lists NEWNAME; Delete's alert reads `Delete DSK1.NEWNAME?`; after Cancel, `No alert is open` and the file is still there.
9. `open_window` memoryExplorer; `ui` `{"window":"memoryExplorer","action":"set","id":<the address field>,"value":"A000"}`.
   - Expected: the next list shows `>A000:` rows.
10. Relaunch without `-AutomationMenu`. `open_window` settings, tab Video; `ui` `{"window":"settings","filter":"PopUp"}`; `set` the refresh pop-up to `50 Hz (PAL)`.
    - Expected: `Picked 50 Hz (PAL)`; `state` `{"lines":["8379"]}` a second apart grows by about 50. Set it back to `60 Hz (NTSC)`.
11. `ui` `{"window":"diskExplorer","action":"screenshot"}` and `screenshot` `{"region":[0,0,128,40]}`.
    - Expected: the window at half its size in points, drawn while behind other windows; a 128×40 image.
12. `open_window` `bugReport`; `ui` `set` text into its first two `TextArea`s (text views); Save Report… enables. `pause` first if the window was already open.
13. Without `-AutomationMenu`, Breakpoints' Import… opens an Open panel: `alert` names it, `press` `Cancel` closes it.
14. `ui` `{"window":"basicExplorer","filter":"Row","frames":true}` running and paused: each row's `@x,y wxh` is the same.
15. `ui` `focus` while TiMac is in the background replies that no window is key (macOS won't let it come forward itself).
