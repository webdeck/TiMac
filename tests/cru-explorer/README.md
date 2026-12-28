# CRU Explorer test

Window > CRU Explorer and the MCP `cru` tool (`docs/ui.md`, **CRU Explorer**). Reading console bits here must have no side effects: typing still works with the window open.

Last run: 2026-12-18. passed. A 10,000-row log made the app unresponsive for about 2 minutes (not investigated).

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES`; `open -g -a <built TiMac.app> library/carts` once. Default settings: TIPI at >1000, Myarc HFDC at >1100, SuperAMS on.
2. `open` `extended_basic.rpk`, then `open_window` `cruExplorer` with `tab` `9901`. The window shows Interrupt mode and INT1 and INT2 masked on (Mask row 1 1 0 …).
3. `cru` `record` with `hideConsole` true, then `type` ` 2{READY}PRINT 6*7{ENTER}` and `wait_for_text` ` 42`. Typing works with the window open.
4. `cru` `log`: entries from the HFDC's DSK1.LOAD search (for example `LDCR R12 >111C` and `SBZ R12 >1100`), none below R12 >0800.
5. `cru` `set` with `r12` `002C`, `value` 1 while running: refused ("Pause first"). `pause`, then the same `set`: `cru` shows row >0020 W with bit 6 (bit 22, CS1 motor) at 1. Set it back to 0.
6. In the window's Bits tab: a heading for Console, then each card with its R12 (Myarc HFDC: R12 >1100). While paused, W cells are buttons; clicking the >0020 row's bit 6 flips it (check with `cru`). Card bits never written show `·`.
7. `open_window` `cruExplorer` with `tab` `Log`: Record has become Stop, **Hide console bits** is on (the filter from step 3) and the count reads `10,000 of N`.
8. `cru` `stop`, then `resume`.
9. `cru` with `names` true (the tooltip text): `>1002 TIPI bit 1: reset the TIPI (write 1)`, `>1104 Myarc HFDC bit 2: floppy motor on; read: motor off (or DIP switch 2)`, `>1140 Myarc HFDC bit 32: card select (ROM at >4000) (as bit 0)`, `>1E02 SuperAMS 8 MB bit 1: mapping on`.
