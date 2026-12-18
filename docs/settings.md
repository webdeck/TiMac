# Settings

## Settings

The window reopens on the last tab shown (`@AppStorage` `SettingsTab`, tagged by the tab names; MCP `open_window` sets it).

`SettingsModel` and `SettingsView` cover, tab by tab:
- **P-Code card** (Emulator tab, `PCodeCardEnabled`, default off): asks, then resets the console. Disabled without its ROMs. See `docs/pcode-card.md`.
- **SID Master 99** (Emulator tab, below Enable Speech Synthesizer; `SIDMaster99Enabled`, default off) and its chip (`SIDMaster99Chip`: 0 = 6581, the default, 1 = 8580): both apply at once, no reset (`SIDMaster99.reloadSettings`, also from `applySavedSettings`). See `docs/sid-master-99.md`.
- **FORTi Sound Card** (Emulator tab, below SID Master 99; `FORTiEnabled`, default off): applies at once, no reset (`FORTi.reloadSettings`, also from `applySavedSettings`); the card's chips start silent. See `docs/forti.md`.
- Emulator, in groups split by dividers: Console, the Grommy2 (see `docs/grommy2.md`) and Single-step debugger board; Volume, Enable Speech Synthesizer and Play Cassette Audio; Joystick Port and Alpha Lock Blocks Joystick Up; Appearance and Explorer Windows Update (CPU turbo mode is Emulator > Turbo Mode, saved as `CPUTurboMode`):
  - Explorer Windows Update: 20 (default), 10 or 5 times a second, or once a second (`AppModel.explorerUpdatesPerSecond`, saved as `ExplorerUpdatesPerSecond`), for slower Macs: each explorer refresh runs on the main thread, which also draws the emulator window. Worded in times a second, not Hz, for users who don't know the unit. Takes effect at once;
  - master volume, with a 1397 Hz preview beep (the TI startup beep) mixed into the sound chip output;
  - Appearance: Light, Dark or Auto (follows the system, the default), chosen from window thumbnails as in the system's Appearance setting (`AppearanceSelector`, drawn in SwiftUI). Saved as `Appearance`; `SettingsModel.setAppearance` sets `NSApp.appearance` (nil for Auto), at launch in `applicationWillFinishLaunching` so no window opens in the wrong one first. Status circles in the CPU and VDP Explorers use `.primary`, not black, so they show in dark mode;
  - Memory Expansion (on the **Memory Exp** tab, after Video; icon `TabMemoryExp`, a DIP chip), a pop-up menu: None, 32k (the default), a 1, 2, 4 or 8 MB SuperAMS, a Myarc 128K/512K (`MyarcMemSize`, with its CRU Address >1000 or >1900, `MyarcMemCRUBase`, and Keep RAM when off, `MyarcMemKeepRAM`, with Clear RAM…), or a CorComp 256K/512K (`CorCompMemSize`, CRU Address >1000 or >1400, `CorCompMemCRUBase`, DSR v3.1 or v2.42, `CorCompMemVersion`, Keep RAM when off, `CorCompMemKeepRAM`, Clear RAM…). The same tab holds the Horizon RAMdisk 4000B group (`docs/memory-cards.md`). It's stored as three settings, `Memory32kEnabled`, `SAMSEnabled` and `SAMSSize` (megabytes, 1 when unset); with the SuperAMS chosen, the 32k one stays on but is unused. Changing it asks first, then resets the console (the new values apply in the reset's `prepare`), so software sizes the new card at start-up.
    - **Mapper over 1 MB.** The 1 MB card keeps MAME's 8-bit mapper (a read returns the page in both bytes; either byte written sets it, so a word's even byte wins). Larger cards latch the odd byte separately, as Classic99 and js99er do: page = ((odd byte << 8) | even byte) & (pages - 1), so software writes page >102 as the word >0201; a read returns the even byte high and the odd byte low. Changing the size keeps the RAM (allocated at 8 MB) and the registers; pages past the new size wrap.
    - Tested: a standalone `swiftc` test of each size (word and byte writes, read-back, the top page, wrapping, back to 1 MB); in the app at 8 MB, an Extended BASIC `CALL LOAD`/`CALL LINK` routine that maps page >7FF at >A000 and stores >5AA5: the register read back >FF07 and the Memory Explorer showed >7FF and the marker. No SAMS-aware program (RXB, a SAMS test) was run. The SuperAMS replaces the 32K expansion: `MainMemoryPool` routes >2000–>3FFF and >A000–>FFFF to it, so the Memory Explorer shows the mapped pages. While it's on, the Memory Explorer also shows the mapper (mode, and the page in each RAM block; click a page to open it) and a SAMS Page view of any physical page (`MemoryPoolViewModel.source`, `SAMSMemory.physicalByte`; page numbers have three hex digits above 1 MB), and its window grows to 470 pt;
  - Joystick Port: Joysticks, Mechatronics Mouse or, with its ROM, MBX (`JoystickPortMBX`; see `docs/mbx.md`);
  - Alpha Lock Blocks Joystick Up, off by default (see `docs/input.md`);
  - Single-step debugger board, off by default (`SingleStepDebuggerBoard`, `TMS9900CPU.singleStepBoard`; see `docs/interrupts.md`);
  - Enable Speech Synthesizer, on by default;
  - Play Cassette Audio, on by default (`CassetteAudioEnabled`; see `docs/cassette.md`).
- Video: the VDP, and the refresh rate, 60 Hz (NTSC, default) or 50 Hz (PAL; `VDPRenderClock.refreshRate`, saved as `VideoRefreshRate`). The rate takes effect at the next frame, without a reset;
- Disks: the disk controller, None, TI Disk Controller, CorComp Disk Controller, CorComp Disk Controller Rev A, Myarc Disk Controller or Myarc HFDC (HFDC by default; resets the console); with a CorComp card, four DSKn head step pickers (15/10/6/3 ms, default 6 ms; `CorCompHeadStep`, the card's DIP switches, read live); with the Myarc Disk Controller, Controller chip WD1770/WD1772 (`MyarcDDCCWD1772`, resets the console after a confirm), Turbo switch (`MyarcDDCCTurbo`) and four DSKn head step pickers (6 ms, or 20 ms/2 ms; `MyarcDDCCHeadStep`, read live);
- TIPI: see `docs/tipi.md`;
- FinalGROM99: see `docs/finalgrom99.md`;
- StrangeCart: image picker (while inserted), flash image file, SCD1 folder; see `docs/strangecart.md`;
- GRAM Kracker: Off/On, the five switches, Clear GRAM…, Save GRAM…, Restore GRAM…; see `docs/gramkracker.md`;
- Updates: check on launch, include betas, Check for Updates Now, last check time; see `docs/updates.md`;
- ROMs (called BIOS before; a saved BIOS selection opens ROMs): the folder of MAME ROM set zips and what was found in each;
- Debugging: per-subsystem debug logging. Logs go to `~/Library/Logs`. Shown only with the debug flag (below).

## Debug flag

Launched with `--args -Debug YES` (`SettingsModel.isDebugEnabled`), the app shows the Debugging tab, the CPU and VDP Explorers' Debug Output checkboxes, and the Timing Stats and Slow Opcode Stats windows (at the bottom of the Window menu, with no shortcuts). Without it:
- nothing goes to stdout: a module-level `print` in `SettingsModel.swift` shadows `Swift.print` and drops everything (stderr, used by the MCP server and Automation menu, is unaffected);
- the debug getters (`SettingsModel.getDebug…`) return false, so saved debug logging doesn't run with no UI to turn it off;
- SceneBuilder doesn't allow `if`, so both stats windows still exist; a `CommandGroup` on Timing Stats lists them at the end of the window list, only with the flag. One restored at launch closes again (`debugWindowOnAppear`).

- Tab icons: SF Symbols, except Emulator (the console: `TabConsole4A`, or `TabConsole4` for the TI-99/4), FinalGROM99, StrangeCart and GRAM Kracker, which are template SVG line drawings in `Assets.xcassets` (`Tab*.imageset`).

## Test build

`tools/build-test-app.sh` builds the Release app as "TiMac Test" into `build/test` and prints its path. The script sets `TIMAC_ID_SUFFIX=.Test` (bundle IDs `com.webdeck.TiMac.Test` and `com.webdeck.TiMac.Test.TIFilePreview`) `TIMAC_NAME_SUFFIX=" Test"` (the display name) and `TIMAC_UPDATE_CHECKS=NO` (Sparkle's `SUEnableAutomaticChecks` in `Info.plist`, so no update offer interrupts a test). The suffixes are empty in normal builds, and `TIMAC_UPDATE_CHECKS` is `YES` on the app target. A different bundle ID means a different sandbox container. Settings, folder grants, the FinalGROM 99 and TIPI folders, and window positions are all kept apart from the normal app's, so testing doesn't change the user's settings. The test app starts with no folder grants. Before the first automation run, launch it once without `-AutomationMenu` and choose the ROM folder: the startup ROM alert is modal, so `open -a <test app> roms` can't reach it. Then run `open -a <test app> carts` (or `disks`) once. Both apps are named TiMac.app, so open them by path. To test a Quick Look change with it, see **Testing a Quick Look change** in `docs/disks.md`.
