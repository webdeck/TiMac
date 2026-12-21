# Keyboard settings

Settings > Keyboard (the key map and ALPHA LOCK), the Cartridges and Memory tabs, and the resizable Settings window. See **Key map** in `docs/input.md` and `docs/settings.md`.

Last run: 2026-12-21, in TiMac Test with the MCP server and a temporary MCP tool that posted `NSEvent` key events (since removed). All steps passed; the real controller (step 5) and Caps Lock in another app (step 7) were checked by hand.

Key events must be real ones: `type` pastes, and pasting ignores the map. Press the keys by hand, or post events from a temporary hook (**Debugging the running app** in `CLAUDE.md`). Turn Grommy2 off before choosing the TI-99/4: it holds a 99/4A's GROMs, and the 99/4 hangs at the title screen.

Key program, in Extended BASIC (`KEY(0,…)` on the 99/4):

```
1 ON BREAK NEXT
10 CALL KEY(5,K,S)::IF S<1 THEN 10
20 PRINT K;::GOTO 10
```

1. **Defaults.** `a 1 - [ '` print 97 49 45 91 39. ⇧A ⇧2 ⇧' ⇧/ ⇧- print 65 64 34 63 95. ← ↑ ⌦ ⌥4 ⌃A print 8 11 3 2 129.
2. **Remap** on the FCTN layer: BACK to F9, ← to Delete as well, `[` to ⌥5 as well.
   - F9 prints 15, Delete and ← 8, ⌥5 and `[` 91, ⌥2 still 4 and `5` still 53.
   - ⌥5 gives the message "⌥5 moved from FCTN-5 (BEGIN) to FCTN-R ([). FCTN-5 (BEGIN) has no Mac key now."
   - Giving F9 to CLEAR says it moved from BACK, and giving it back says the reverse.
   - Escape can be recorded, and doesn't close the popover. The x clears a key.
3. **Modifiers.** On Alone, record Control for FCTN: ⌃2 prints 4, and the message says CTRL has no Mac key.
4. **Joystick key.** Give Q to Z. Q prints 122. With `CALL JOYST(1,X,Y)::CALL KEY(1,K,S)` in a loop (joystick port on Joysticks), Q reads 18 (fire), ← gives X -4 and Z reads 15.
5. **Pasting** `REM qQ[` still types Q and `[`. A controller button set to F9 types what F9 does (by hand, with a real controller).
6. **Paper Feed.** With the Thermal Printer on, holding End feeds paper, and it stops on release. Record F10 instead, then give F10 and End to CTRL-B: the message says Paper Feed has no Mac key, End no longer feeds, and it prints 130.
7. **ALPHA LOCK.** Same as Caps Lock: down while Caps Lock is on. Opposite: down while it's off; switching applies at once, and at launch. Toggling Caps Lock with another app in front, then coming back, updates it (by hand).
8. **Relaunch.** The map and the ALPHA LOCK choice are kept.
9. **TI-99/4.** The picture has 40 keys and two layers, ALPHA LOCK is disabled, and Restore Defaults is disabled though the 99/4A's map has changed. Record F9 for SHIFT-Z and ⌥5 for SHIFT-C: they print 15 and 2, and Delete prints nothing. ⇧6 prints 94 and `'` 39.
10. **Restore Defaults** on the 99/4A: step 1's results again, and Paper Feed is End.
11. **Window.** At the minimum height every tab whose content is taller shows a scroll bar, and the width stays fixed. With `-Debug YES` all eleven tabs fit in the toolbar. A saved `SettingsTab` of `GRAM Kracker`, `Memory Exp` or `BIOS` opens Cartridges, Memory or ROMs.
12. **Cartridges.** Insert FinalGROM99, Insert StrangeCart and GRAM Kracker On/Off work from the tab.
13. **Bug report** (`tests/bug-report`) with a changed map, a breakpoint and a serial connection: `settings.txt` lists the changed keys by name and the other two as JSON, with no folder paths.
