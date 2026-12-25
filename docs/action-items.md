# Action items

Things that need Mike, collected while the stages for `docs/follow-ups.md` and the feature gaps are built. Remove an entry once it's handled.

- **Betas:** decide whether to release one after the small items and tools, and one after the cards.
- **Release notes for 1.8 and 2.0b3:** add the saved state fix, which 1.7.1 and the betas need too. For example: "Restoring a saved state from a console whose ROMs you don't have no longer freezes the emulator." Add the sound fix too (1.7.1 and both betas have the bug): "A beep no longer occasionally stays on until the next sound."
- **Tests still to run**, from the regression of 2026-12-25; the rest passed on both branches:
    - A real mouse: `tests/tipi-mouse` on `main`, which has no MCP `mouse` tool, and the Mechatronics mouse there.
    - The Mac's keyboard and a game controller: `tests/keyboard-settings`, and step 8 of `tests/ir-handsets`.
    - A microphone: `tests/mbx` with the MBX's own headset setting.
    - A serial adapter and a printer: steps 11 and 11a of `tests/rs232`, and the Thermal Printer to a Mac printer.
    - Clicks and drags a script can't do: context menus (step 11 of `tests/basic-explorer` and `tests/xb-explorer`), and the Heat Map's dragging and selecting.
    - By eye: Quick Look of a p-System disk in the Finder (step 12 of `tests/pcode-card`). By ear: sound at normal volume.
    - Not run by the scripts: step 8 of `tests/breakpoints-export-import` (it asks only after a file is picked in the Open panel), and steps 8, 16 and 20 of `tests/mcp-server` (they start `claude -p`).
- **Check for Updates:** `tests/updates` needs a signed release build, so run it with the next release.
