# Action items

Things that need Mike, collected while the stages for `docs/follow-ups.md` and the feature gaps are built. Remove an entry once it's handled.

- **Betas:** decide whether to release one after the small items and tools, and one after the cards.
- **Release notes for 1.8 and 2.0b3:** add the saved state fix, which 1.7.1 and the betas need too. For example: "Restoring a saved state from a console whose ROMs you don't have no longer freezes the emulator."
- **Tests by hand**, from the regression of 2026-12-25; everything that can be scripted passed on both branches:
    - A real mouse: `tests/tipi-mouse` on `main`, which has no MCP `mouse` tool, and the Mechatronics mouse there.
    - The Mac's keyboard and a game controller: `tests/keyboard-settings`, and step 8 of `tests/ir-handsets`.
    - A microphone: `tests/mbx` with the MBX's own headset setting.
    - A serial adapter and a printer: steps 11 and 11a of `tests/rs232`, and the Thermal Printer to a Mac printer.
    - Clicks and drags a script can't do: context menus (step 11 of `tests/basic-explorer` and `tests/xb-explorer`), and the Heat Map's dragging and selecting.
- **Check for Updates:** `tests/updates` needs a signed release build, so run it with the next release.
