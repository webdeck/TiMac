# Action items

Things that need Mike, collected while the stages for `docs/follow-ups.md` and the feature gaps are built. Remove an entry once it's handled.

- **Betas:** decide whether to release one after the small items and tools, and one after the cards.
- **Tests still to run**, from the regression of 2026-12-25; the rest passed on both branches:
    - Two serial adapters and a null-modem cable: steps 11 and 11a of `tests/rs232`.
    - Not run by the scripts: steps 8, 16 and 20 of `tests/mcp-server` (they start `claude -p`).
- **Check for Updates:** `tests/updates` needs a signed release build, so run it with the next release.
