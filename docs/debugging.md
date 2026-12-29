# Debugging the running app

**Use the MCP server first, in the test build.** `tools/build-test-app.sh` builds "TiMac Test" (bundle ID `com.webdeck.TiMac.Test`, its own sandbox container, so test settings never touch the user's) into `build/test` and prints its path; test with that app, not the user's. Launch with `open -g -a <test TiMac.app> --args -MCPServer YES -AutomationMenu YES` (the automation flag lets `open` load files without confirmation alerts), then `open -g -a <test TiMac.app> library/carts` (or `disks`) once to grant the sandbox that folder. Add `-MasterVolume 0` to run it silently; other settings work the same way (`docs/settings.md`). The repo's `.mcp.json` connects Claude Code; a headless run uses `claude -p '…' --mcp-config .mcp.json --strict-mcp-config --allowedTools mcp__timac`. Tools and details: `docs/mcp.md`.

## Which tool to use

| To | Use | Instead of |
|---|---|---|
| Type keys, a program, `RUN` | `type` (same `{…}` escapes as `app_type`; returns when the last key is seen) | `app_type`, matrix hooks |
| Wait for a program's output | `wait_for_text` on text the listing doesn't contain (`SUM 42`, not `SUM`) | `{WAIT}` guesses, polling screenshots |
| Read the TI screen | `read_screen`; `screenshot` for bitmap screens, sprites and colours | `app_screenshot` |
| Read registers, >8379, VDP state, scans per second | `state` | the Automation State panel, `onAppear` print hooks |
| Read or patch memory, VRAM, GROM, the Geneve's physical pages | `peek`; `poke` while paused | Memory/VRAM Explorer, hooks |
| Insert a cartridge, disk or tape | `open` (a path in the granted folder, such as `LANGUAGE/BASIC/extended_basic.rpk`; `carts`, `disks`, `tapes` and `FinalGROM99` are sorted by genre, so look up a bare name or old path from a doc or test with `tools/library-find.sh` (`docs/library.md`); with `drive`, a folder as a disk) | `open -g -a <app> file` |
| Load an assembled `.obj` or an option 5 program and run it | `load_object` (`files`, `start`, `run`) | the Editor/Assembler's menus |
| Remove the cartridge | `remove_cartridge` | Cartridges > Remove Cartridge |
| Open, close an explorer or Settings, or pick its tab | `open_window` (with `tab`), `close_window` | the Window menu, tab clicks |
| Save or restore the whole machine | `save_state`, `load_state` (paused) | — |
| Switch the whole setup (settings and media) | `favorites` (`add`, `apply`, `list`, …) | the Favorites menu |
| Stop, single-step, reset | `pause`, `step` (with `count`), `resume`, `reset` | the CPU Explorer buttons |
| Undo instructions | `step_back` (`enabled` first, then `count`) | the CPU Explorer |
| Count cycles between two addresses | `cycles` (`start` with `from`, `to`) | the CPU Explorer |
| Turn on Classic99's debug opcodes, read what programs print | `debug_log` (`enabled`, `clear`) | Settings > Emulator, the CPU Explorer |
| Send LOAD, turn the single-step debugger board on or off | `load_interrupt` (`single_step_board`) | Emulator > Load Interrupt, Settings > Emulator |
| Stop on an access | `breakpoints` with `set` (Export's JSON), then `state`/`peek` | the Breakpoints window |
| Read CRU bits, log CRU instructions | `cru` (`state`, `record`/`log`) | the CRU Explorer |
| Find the hottest bytes, set the heat map range, reset it | `heatmap` (`top`, `set`, `reset`, `record`) | the Heat Map window |
| Read sound chip registers, log sound writes | `sound` (`state`, `record`/`log`, `set`) | the Sound Explorer |
| Read speech status and frames, log speech commands, say a ROM word | `speech` (`state`, `record`/`log`, `words`, `speak`) | the Speech Explorer |
| Read Grommy2 mode and banks, log its commands, power cycle it | `grommy2` (`state`, `record`/`log`, `power_cycle`) | Settings > Emulator |
| Fit the GRAM Kracker, flip its switches, save or restore its GRAM | `gramkracker` (`state`, `fit`, `set`, `clear`, `save`, `restore`) | Settings > Cartridges |
| Fit the PGRAM or HSGPL, clear the PGRAM, load or read a flash chip | `gromcards` (`state`, `set`, `clear`, `load`, `peek`) | Settings > Cartridges |
| Switch the P-Code card, read its state, step p-code | `pcode` (`state`, `step`, `step_over`, `set`) | Settings > Emulator, the p-Code Explorer |
| See MDOS's tasks, page owners and open files, log its system calls, step by call | `mdos` (`state`, `tasks`, `pages`, `files`, `record`/`log`, `step`, `step_over`) | the MDOS Explorer |
| Fit the RS232/PIO cards, connect a port, send bytes to the TI, read its traffic, end a printer job | `serial` (`state`, `set`, `connect`, `send`, `log`, `printer`) | the Serial Explorer |
| Attach the Thermal Printer, choose its output, feed paper, end or save a job | `thermal` (`state`, `set`, `feed`, `print`, `discard`, `pages`) | the Thermal Printer window |
| Plug in the MBX, press its keys, speak to it, read its RAM | `mbx` (`state`, `set`, `press`, `stick`, `say`, `peek`, `power_cycle`) | Settings > Joysticks, the MBX Keypad window |
| Step the MBX's 6809, disassemble it, edit its RAM and registers, log the TI link | `mbx` (`registers`, `disassemble`, `step`, `step_over`, `poke`, `set_register`, `record`/`log`) | the MBX Explorer |
| Fit the IDE card, pick its clock, insert its drives, make an image, clear or import its SRAM | `ide` (`state`, `set`, `new_image`, `clear_sram`, `import_sram`) | Settings > Disks |
| Fit the SCSI card, pick its DSR and block mode, insert disks and CDs by ID, make an image | `scsi` (`state`, `set`, `insert`, `eject`, `new_image`) | Settings > Disks, the Disks menu |
| Fit the CF7+ or nanoPEB, insert its card, make one, load or save a volume | `cf7` (`state`, `set`, `insert`, `new_image`, `import`, `export`) | Settings > Disks, the Disk Explorer |
| Insert the StrangeCart, list or select its images | `strangecart` (`state`, `insert`, `select`) | Cartridges > Insert StrangeCart, Settings > Cartridges |
| Connect the TI-99/4's IR handsets, hold their keys and joysticks | `handsets` (`state`, `set`, `hold`) | Settings > Joysticks |
| Hold joystick directions | `joystick` | the Automation menu's Hold/Release |
| Move a captured mouse, hold its buttons | `mouse` | dragging in the emulator window |
| Quit the app | `quit` (the app ignores `kill`'s SIGTERM) | `kill -9` |
| Read a window's controls, press, select (table rows), type into a field, pick a pop-up item | `ui` (`list` with `filter`, `press`, `select`, `set`; `frames` for paused/running row sizes) | computer-use screenshots and clicks, `app_ax_find` |
| See a window (layout, colors) | `ui` `screenshot` (offscreen, `scale` 0.5) | `app_screenshot` |
| Run a menu item, see what's enabled | `menu` (`list`, `choose` `"Edit > Stop Pasting"`) | `app_menu` |
| Read or answer an alert (ROMs Needed, Rename…, Delete…) | `alert` (`read`, `press` with `button` and `text`) | clicking it |
| Type for software that reads keys itself (loaders, name entry, fire timing) | `type` with `key_ms` (100) | `app_key`, `hold_key` |
| Copy/paste tests | `pasteboard` (`get`, `set`); save and restore the user's clipboard around it | `pbcopy`/`pbpaste` with full-screen control |
| Fewer tokens | `read_screen` `rows`, `state` `lines`, `screenshot` `region`, `ui` `filter` | whole screens and dumps |

## Fallbacks

For what the MCP tools don't cover (Finder, Quick Look, context menus, Open/Save panels without `-AutomationMenu`):
- **Automation menu** (`-AutomationMenu YES`): pop-up pickers become radio groups that background computer-use can click, an Automation menu (driven with `app_menu`) shows a state panel, alerts that only inform go to the panel and stderr, and Open/Save panels use a folder opened with `open -a`. See `docs/automation.md`.
- **Computer-use `app_type`** into the emulator's keyboard text input (an AXTextArea) types anything in the background. The computer-use tools refuse menu items that read the clipboard (Paste to TI Keyboard), `app_key` sends only some keys in the background, and pop-up and context menus can't be opened in the background.
- **A temporary, clearly marked hook** in the emulator window's `onAppear` in `TiMacApp.swift`, for state no tool shows. It can set `KeyboardMatrix.shared.matrix[row][col]` and print, which you read with GetConsoleOutput. Synthetic key events from such a hook: build them with `NSEvent.keyEvent(with:...)` for the emulator window and queue them with `NSApp.postEvent(_:atStart:)`; the window must be key and the app frontmost (`NSApp.activate(ignoringOtherApps:)`). Remove the hook afterwards.
- `sample <pid> 3` to profile threads. To measure main-thread idle, count the `__CFRunLoopServiceMachPort` samples.
- lldb Objective-C expressions with `@import AppKit;` on thread 1 for window and menu actions. Iterate over `[[NSApp windows] copy]`.
- Compile pure emulator logic standalone with `swiftc` plus stubs, in a scratch directory.

## What doesn't work

- Device-interaction tools don't support macOS, and AppleScript and screencapture are blocked.
- The scheme builds Release, so RunCodeSnippet fails and lldb Swift expressions can't see app types.
- The sandbox blocks `/tmp`, the app container, and `defaults write`, so external trigger files and preference keys don't work.

## Tips for tests


- **Use Extended BASIC, not TI BASIC.** It's much faster (line entry, LIST), and lists XB programs correctly. `open` `LANGUAGE/BASIC/extended_basic_noload.rpk` if another cartridge is inserted; use TI BASIC only when the test is about TI BASIC.
- **Extended BASIC without the startup search:** `extended_basic_noload.rpk` is Extended BASIC 1.1 with one GROM byte changed (>63A4, >FF to >00), so it goes straight to `* READY *`, 2 s after the menu choice whatever the disk controller. Use it wherever a test says `extended_basic.rpk`, with the same keys. Use the original only when the test is about the search itself (a disk that starts by its `LOAD` program, `tests/cru-explorer` step 4) or about the original's bytes (`tests/gpl-disassembly`). `RUN "DSK1.LOAD"` works in both. `library/` isn't in git, so on a new copy make it with `tools/make-noload-xb.py` (the command is in the script), then scan the library.
- **The original's startup delay.** After choosing it from the menu, it first searches for `DSK1.LOAD`, with no keyboard scans. With DSK1 empty, `* READY *` comes 17 s after the menu choice with the HFDC, 10.5 s with the TI Disk Controller and 2 s with no controller, the same as in MAME, so a blank screen isn't a hang. Put `{READY}` after the menu choice instead of a fixed wait, and give `wait_for_text` a `timeout` of 30.
- **RXB 2026 never shows `READY`.** Its splash screen waits 11 s for a key, then it searches each drive for a LOAD program (blank for 15 s per empty floppy drive with the HFDC, flashing `* RXB *` between them) and starts over, as in MAME. Press space at the splash screen for its `>` prompt.
- **No waits needed between lines.** `TextPaster` holds each key until the TI's keyboard scan has seen it (see **Pasting text** in `docs/input.md`), in turbo, so a key typed while the interpreter stores a line, or during a menu change, just waits. `" 1"` then a whole program reaches TI BASIC from the title screen with no `{WAIT}`. Turbo ends when the last key is seen, so `RUN` and `LIST` at the end run at normal speed. Use `{READY}` where the TI is busy or reads keys for itself: it waits until the keyboard is scanned steadily. For example ` 2{READY}` starts Extended BASIC and waits out its DSK1.LOAD search (XB scans once as it starts and discards that key), and `LIST{ENTER}{READY}RUN{ENTER}` keeps XB's LIST, which checks keys to pause, from eating the R.
- **Without `-AutomationMenu`,** a cartridge opened after launch asks first (an alert background clicks can't press); one opened at launch inserts at once.

## Checking interrupts

To check interrupt delivery, read >8379 (`state` shows it, or `peek` it) a second apart. The console ISR increments it once per VDP interrupt, so it should grow by 60 per second (50 with Settings > Video at 50 Hz).

## F18A testing

GLASSWORK unlocks an F18A-class chip (F18A, PICO9918, PICO9918 PRO in Settings > Video) and leaves it unlocked, for the VDP Explorer's Enhanced, Palette, Status, GPU and Memory tabs. Cartridges > Insert FinalGROM99, then `type` `" 2{READY}"`, `B{READY}` (DEMOS), `B{READY}` (F18A) and `K` (GLASSWORK) in the browser; `read_screen` shows each list. The image is `library/FinalGROM99/DEMOS/F18A/glasswork-v4-8.bin`. If FinalGROM99 is already inserted, Insert is disabled. After a console reset the TI menu doesn't list GLASSWORK (its ROM has no `>AA` header). Either way, Cartridges > Reset FinalGROM99 brings back the browser; wait for `PRESS ANY KEY` (`wait_for_text`, or `{WAIT 3000}`) before typing `" 2"`, or the keys go in before the reset.

## Parsec start sequence

`type` `" 2"`, then a space at the Parsec title, then `Q`. Through the matrix (a hook): space (row 1, col 0), "2" (row 4, col 1), space, then Q (row 6, col 5).
