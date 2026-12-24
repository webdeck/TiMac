# Action items

Things that need Mike, collected while the stages for `docs/follow-ups.md` and the feature gaps are built. Remove an entry once it's handled.

- **Review and push** the new commits on `main` and `geneve`. Nothing has been pushed.
- **Speed steps:** listen to a game with music at 2×, 4× and 8× (Emulator > Speed). Interrupts stay at 60 a second and the CPU scales as it should, but nobody has listened to it.
- **Your clipboard:** testing `CLIP` replaced what was on the Mac clipboard. Its plain text was put back, but not its formatting (it held rich text copied from a web page).
- **Favorites:** try dragging to reorder in Favorites > Manage Favorites…, and Quick Look (space bar) on an exported `.tifavorite` in Finder. Both were checked only without the mouse and Finder.
- **Betas:** decide whether to release one after the small items and tools, and one after the cards.
- **GCC map file, if you have one.** The `.elf` reader is proven with a real program, but no linker map (`-Map`) was on this Mac, so that reader has only been tested with made-up text. Load one with Load Symbols… and see that its labels appear.
- **PGRAM and HSGPL software:** the cards match MAME, but their own software isn't on this Mac. Wanted: the PGRAM's loader disk (`PGSYSTEM`), and the HSGPL's DSR and GROM images (or MAME's nvram files of a card that's set up).
- **Hexbus interface for the TI-99/4A:** its DSR ROM isn't in the MAME files here. With it, the HX5102 could work on a 4A.
- **Settings pictures:** look at Settings > Disks with the HX5102 chosen on a TI-99/8. Its text was read, but the window wasn't seen.
- **Known bug, older than the HX5102:** after restoring a saved state made by a `main` build, a Geneve stays on the swan at its next boot until TiMac is relaunched. `carts/tistate-baseline.tistate` shows it. Decide whether it's worth fixing before `geneve` is merged.
