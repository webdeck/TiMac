# GRAM Kracker

Miller's Graphics GRAM Kracker: plugs into the cartridge port and has its own slot for a cartridge. `GRAMKracker.swift` is ported from MAME `bus/ti99/gromport/gkracker.cpp` (Michael Zapf, LGPL-2.1+).

## Shape

- Not a `CartridgeBoard`: a singleton fitted in front of the slot, like `Grommy2`. `MemoryBus.module` stays the cartridge in its slot.
- Settings > Cartridges, GRAM Kracker section (`GRAMKrackerSettingsView`): Off/On (`GRAMKrackerEnabled`; asks and resets), the five switches (`GRAMKrackerSwitch1`–`5`, MAME's values, applied at once through `reloadSwitches()`), Clear GRAM, Save GRAM… (`ramData`, MAME's raw 80K nvram format) and Restore GRAM… (refuses a file that isn't exactly 80K, confirms, then `load(_:)` inside `resetSystem`). The actions live in a `CartridgeModel` extension (`clearGRAM`, `saveGRAM`, `restoreGRAMWithPanel`, `restoreGRAM(from:)`), shared with the Cartridges menu, which has Enable/Disable GRAM Kracker (`setGRAMKrackerEnabled`, shared with Settings) and, only while it's in, the switches (`GRAMKrackerSwitchMenu`, a `Picker` on `@AppStorage(sw.key)` in `EmulatorCommands.swift`), Clear/Save/Restore GRAM and Restore Recent GRAM (`RecentFiles` `.gram`, noted on save and restore). Settings' status line refreshes on `CartridgeModel.settingsChanges`. Quick Look previews a saved file (`.nvram`, imported UTI `com.webdeck.timac.gram-kracker` in the app's `Info.plist`, listed in the extension's `QLSupportedContentTypes`): `RPKCatalog.gramKrackerListing` gives each GRAM bank's and RAM bank's header summary (GRAM n at GROM address n × >2000, the RAM banks at >6000), "empty" or "no header"; a file that isn't 80K throws, leaving Quick Look's usual preview. Checked in Finder on `saves/gk99.nvram`.
- Always the 80K model (MAME): `ram` 0x00000–0x0FFFF is GRAM 0–7 indexed by the GROM address, 0x10000 and 0x12000 the two >6000 banks.

## Decode (MAME)

| GROM | GK answers from RAM when | Loader |
|---|---|---|
| 0 | SW2 = GRAM 0 | — |
| 1 | SW3 = GRAM 1-2 and the loader is off | SW5 = Loader On (any SW3) |
| 2 | SW3 = GRAM 1-2 | — |
| 3–7 | SW1 = Normal | — |

- GROM writes go where reads would come from RAM; GRAM 0 is also blocked with SW4 = W/P.
- >6000–>7FFF with SW1 = Normal: Bank 1 or Bank 2 read and write. W/P reads bank `ramPage + 1`; a write sets `ramPage = (offset >> 1) & 1` instead of storing.
- Pass-through: the cartridge drives the bus where it decodes (`Module.decodesGrom`: its GROM image's length or a board's `readGromByte`; `Module.decodesRom`: any ROM or board), else the GK, else nothing. Writes reach both. The GK comes before the Grommy2 and the StrangeCart's system GROMs.
- So Init Module Space / Load Module with a ROM cartridge (or the StrangeCart, FinalGROM99) in the slot fail with "Write protect active": the loader writes >6000 and reads back the cartridge's ROM. MAME does the same (`readz` lets the guest override last).
- Boards in the slot: `FinalGROM99Board.readGromByte` returns nil (not 0) for GROMs its mask doesn't load and while it's offline, so GK GRAM shows through there (GROM 3 from the card, GRAM 5 from the GK); without a GK the console still reads 0. The StrangeCart serves all of >6000->FFFF linearly, so it hides GRAM 3-7.
- No prefetch, as MAME: a GROM data read returns the GK's byte at read time (`MemoryBus.readGROM`), not the byte buffered when the address was set. The loader's Save Console sets the GPL address with the loader off, waits for "Restore Op Sys and Loader", then returns to GPL: the buffered byte was TI BASIC's and the loader crashed (stuck tone). A console GROM byte is likewise re-read when the GK stops answering.
- The GK uses the bus's GROM address counter. MAME's GK counter doesn't wrap at 8K; here it wraps as the console's GROMs do (no known software crosses).
- Console reset: `ramPage = 0`; RAM kept.
- A CPU byte write is a word read-modify-write: with a cartridge in the slot, the other byte of the word written to GK RAM is the cartridge's ROM byte (as on hardware).

## Files

- Loader: `gkracker.bin` from `ti99_gkracker.zip` (`BIOSStore.ROM.gkrackerLoader`, SHA1 `a3bd5257…`), loaded in `MemoryBus.loadBIOS()`. Missing: SW5 acts as Loader Off and Settings disables it.
- RAM: `~/Library/Application Support/GRAMKracker/gkracker.nvram` in the container, MAME's raw 80K nvram format (a MAME file can replace it while TiMac isn't running). Written 5 s after a change, on quit, and when the GK is removed. Missing: MAME's `nvram_default` self-test menu in GRAM 3.
- It holds TI's GROMs once the loader copies them: never commit or share it.
- Saved states: `MemoryBus.SavedState.gramKracker` (page and 80K); the switches come back with the settings. Restoring one rewrites the file.

## Debugging

- MCP `gramkracker` tool (`docs/mcp.md`): `state`, `fit`, `set`, `clear`. `peek` `grom`/`cpu` read what the console sees.
- GROM Explorer edits GK GRAM where it answers (not the loader); it shares `MemoryEditor.grom` with MCP `poke`. While paused, a switch change shows only after the explorer reloads (Back/Forward).
- Test: `tests/gramkracker/README.md`.
- The loader reads "Press space bar" with its own keyboard poll, not KSCAN, so `type` holds the key forever (see **Pasting text** in `docs/input.md`). Type a space with `wait: false`, then Edit > Stop Pasting (`app_menu`) releases it, which the loader takes as the press. `{READY}` never returns at those prompts. Its file name prompts use KSCAN and type normally; the cursor starts on the first character of the previous name.
