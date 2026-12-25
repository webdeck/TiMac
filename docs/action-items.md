# Action items

Things that need Mike, collected while the stages for `docs/follow-ups.md` and the feature gaps are built. Remove an entry once it's handled.

- **Betas:** decide whether to release one after the small items and tools, and one after the cards.
- **Tests still to run**, from the regression of 2026-12-25; the rest passed on both branches:
    - A real mouse: `tests/tipi-mouse` on `main`, which has no MCP `mouse` tool, and the Mechatronics mouse there.
    - A game controller: a button set to F9 types what F9 does (step 5 of `tests/keyboard-settings`).
    - A microphone: `tests/mbx` with the MBX's own headset setting.
    - A serial adapter and a printer: steps 11 and 11a of `tests/rs232`, and the Thermal Printer to a Mac printer.
    - Clicks and drags a script can't do: context menus (step 11 of `tests/basic-explorer` and `tests/xb-explorer`), and the Heat Map's dragging and selecting.
    - Not run by the scripts: step 8 of `tests/breakpoints-export-import` (it asks only after a file is picked in the Open panel), and steps 8, 16 and 20 of `tests/mcp-server` (they start `claude -p`).
- **Check for Updates:** `tests/updates` needs a signed release build, so run it with the next release.
