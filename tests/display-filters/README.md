# Display filters

View > Display Filter and Scanlines, and their settings on Settings > Video. See **Display filters** in `docs/ui.md`.

First run `tools/filter-check/run.sh`: it checks the shaders without the app. The steps below are in TiMac Test with the MCP server and `-AutomationMenu YES`. `ui` `screenshot` shows the filtered picture through a separate code path; use computer use's `app_screenshot` to see what the Metal layer really draws.

1. **Every filter**, with Parsec's demo (`parsec.rpk`, `type` `" 2{WAIT 1500} {WAIT 1500}"` with `key_ms` 100): TV (Composite) has colored fringes on the text, TV (Soft) doesn't, Scale4x, hq4x and 2xSaI have rounded edges. The picture is in the same place as with Sharp. Parsec is black for a moment as it starts.
2. **Paused**: changing the filter, Scanlines and the darkness slider redraws the window.
3. **Sizes**: 1×, 2×, 4× and full screen. Scanlines are even.
4. **F18A modes**: GLASSWORK (see **F18A testing** in `docs/debugging.md`). For 80 columns, pause it, set VR0 to 04, VR1 to F0 and VR7 to F4 in the VDP Explorer, then `step`: the shape is the same as with Sharp.
5. **Built-in TMS9918A**: the TI menu's cyan border fills the window, scanlines included.
6. **Screenshots**, paused: with Screenshots off, one with a filter is identical to one with Sharp (552×480). On, it is 1104×960 and shows the filter.
7. **Movies**: with Movies off, 552×480 and sharp. On, 1104×960; a filter changed while recording changes in the movie. Frames are 16.67 ms apart.
8. **Relaunch**: the choices are kept, and the View menu and Settings agree.
9. **Timing**: >8379 still grows by 60 a second.
