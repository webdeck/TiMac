# Multi-cartridge expander

Last run: 2026-12-24, passed on the TI-99/4A; the menu screens are the same as MAME's (`ti99_4a -gromport multi`).

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`; `parsec.rpk`, `ti_invaders.rpk` and `extended_basic.rpk` in the granted folder.

1. `open` Parsec, `expander` `set` `enabled` true, `insert` TI Invaders in slot 2 and Extended BASIC in slot 3. Expected: the menu offers Parsec and `3 FOR REVIEW MODULE LIBRARY`.
2. Press 3 four times. Expected: TI Invaders, Extended BASIC, Parsec, TI Invaders; `expander` shows the slot selected.
3. Start Extended BASIC from slot 3 and `PRINT 6*7`. Pause, `save_state`, empty slot 3, take the expander off, `load_state`. Expected: the expander, its cartridges and slot 3 are back, and `PRINT 6*8` works.
4. `set` `switch` 2, then 4, with a reset after each. Expected: only TI Invaders, then only TI BASIC. Back to 0.
5. `step_back` over a press of 3. Expected: Parsec's menu again, slot 1 selected.
6. `insert` with slot 5, and with a file that isn't there. Expected: errors, nothing changes.
7. Settings > Cartridges: the switch, the four names, and Remove for a slot in use.
