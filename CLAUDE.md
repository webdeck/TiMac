# TiMac

A TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI.

## Hardware emulated

| Component | File | Notes |
|---|---|---|
| TMS9900 CPU | `TiMac/Emulator/TMS9900CPU.swift`, `TMS9900Instruction.swift` | |
| VDP | `VideoDisplayProcessor.swift`, `PICO9918VDP.swift`, `TMS9918AVDP.swift` | pico9918-core (TMS9918, TMS9918A, F18A, PICO9918, PICO9918 PRO) or the built-in Swift TMS9918A; see **VDP** below |
| TMS9919 sound chip | `TMS9919Sound.swift` | Derived from MAME `sn76496.cpp` |
| TMS5200/TMS6100 Speech Synthesizer | `TMS5220Speech.swift` | Ported from MAME `tms5220.cpp`, `tms5110r.hxx`, `tms6100.cpp` (BSD-3-Clause) |
| TMS9901 CRU | `TMS9901CRU.swift` | Interrupts and timer match MAME `tms9901.cpp` |
| Keyboard | `KeyboardMatrix.swift` | |
| Joysticks | `GameControllerJoysticks.swift` | Game controllers via the GameController framework |
| Mechatronic mouse | `MechatronicMouse.swift` | From MAME `mecmouse.cpp`, with the adapter's flip-flop instead of MAME's axis swap; see **Joysticks** |
| Cassette decks CS1/CS2 | `Cassette.swift`, `CassettePort.swift` | From MAME `cassette.cpp`, `cassimg.cpp`, `wavfile.cpp` (BSD-3-Clause); wired as `ti99_4x.cpp`. See `docs/cassette.md` |
| TIPI DSR | `TIPIDSR.swift`, `TIPIWebSocketConnection.swift`, `TIPILocalServer.swift` | Talks to a TIPI over WebSocket, or runs the built-in one (see `docs/tipi.md`). The client is NWWebSocket's, adapted (MIT): the package drops empty messages, and TIPI sends an empty DIS/VAR record as a zero-length binary message, so the TI hung waiting for it. The package still supplies the `WebSocketConnection` protocols |
| SuperAMS (1, 2, 4 or 8 MB) | `SAMSMemory.swift` | Follows MAME `samsmem.cpp`; CRU >1E00, bit 0 = mapper registers at >4000, bit 1 = mapping mode. Over 1 MB, as Classic99 and js99er: see **Settings** |
| Memory map | `MemoryBus.swift` | Console ROM/GROM, 32K expansion, modules, and memory-mapped I/O at >8400–>9FFF |
| TI Disk Controller | `HFDC/TIDiskController.swift`, `FD1771.swift` | Ported from MAME `ti_fdc.cpp` and `wd_fdc.cpp` (FD1771 only); shares the HFDC's drives, see below |
| Myarc HFDC | `HFDC/MyarcHFDC.swift`, `HDC9234.swift`, `MM58274C.swift` | Ported from MAME `hfdc.cpp`, `hdc92x4.cpp`, `fdc_pll.cpp`, `mm58274c.cpp`; drives and formats below |
| FinalGROM 99 cartridge | `FinalGROM99Board.swift` | Ports the cartridge's CPLD (`vhdl/src/basic.vhdl`) and microcontroller (`avr/loader.c`) from github.com/endlos99/finalgrom99, plus the 2.0 beta's prepared `.GCR`/`.GCS` images (github.com/hexbus/finalgrom99 `beta1`) |

- **Reference:** MAME is the behavior reference. Before treating odd game behavior as an emulator bug, compare against MAME. For example, in Parsec FCTN-= does nothing until the ship crashes; MAME does the same.

## Docs (read the one a task touches)

Details per area live in `docs/`. Read the file before working in that area, and keep it up to date instead of this one.

| Area | File |
|---|---|
| ROM sets, `BIOSStore`, BIOS folder | `docs/roms.md` |
| Cartridges, `.rpk`, PCB boards, Gigacart, Module Explorer | `docs/cartridges.md` |
| FinalGROM 99 board, SD folder, selection restore | `docs/finalgrom99.md` |
| Disk controllers (FD1771, HFDC), disk formats, CHD, title bar lights, Quick Look | `docs/disks.md` |
| Disk Explorer (catalog, file decoders, import/rename/delete, sectors, track, log) | `docs/disk-explorer.md` |
| Cassette tapes (CS1/CS2, `.wav`, Tapes menu, title bar cassettes) | `docs/cassette.md` |
| TIPI connection, `tools/tipi-to-chd.py` | `docs/tipi.md` |
| Console models (4A/4QI/99/4), VDPs, pico9918-core, F18A | `docs/console-vdp.md` |
| Pasting text, keyboard input, key pacing, joysticks, mechatronic mouse | `docs/input.md` |
| UI refresh, view models, window size, full screen, memory edits | `docs/ui.md` |
| Interrupts (levels, INTREQ), 9901 timer, clock mode, IDLE, system reset | `docs/interrupts.md` |
| Sound chip and speech output, mixing, speech ports, ROM bit order, FIFO | `docs/audio.md` |
| Settings tabs, SuperAMS sizes | `docs/settings.md` |
| Breakpoints window, hooks, checks | `docs/breakpoints.md` |
| Automation launch flag (background-clickable pickers, Automation menu) | `docs/automation.md` |
| MCP server launch flag (`type`, `read_screen`, `state`, `peek`/`poke`, `open`, `pause`/`step`, `screenshot`, `quit`, `wait_for_text`, `breakpoints`, `joystick` tools) | `docs/mcp.md` |
| Licenses of ported code, packages and bundled tools; what a release needs | `docs/licensing.md` |
| Possible follow-ups | `docs/follow-ups.md` |

## Rules that apply everywhere

- ROMs, cartridge images and disk images must never be committed (`roms/` and `FinalGROM99/` are git-ignored; ROMs and images were expunged from the history).
- `HFDC/` is compiled into the `TIFilePreview` extension too, except `HDC9234`, `MFMHardDisk`, `MM58274C` and `MyarcHFDC`, so app-only code that uses the card goes outside that folder.
- Keep HFDC scheduler times whole nanoseconds (`MFMHardDisk` counts 100 ns cells by division).

## Build and run

- The `TiMac` scheme builds **Release**. Swift 5 language mode, default isolation is nonisolated, strict concurrency is minimal, deployment target macOS 14.6.
- Release disk image: `tools/make-dmg.sh` (see `docs/licensing.md`).
- The app is **sandboxed** (`com.webdeck.TiMac`, `TiMac.entitlements`).
- The project file lists files explicitly. Add new source or resource files through Xcode (or XcodeWrite) so they join the target. Copying a file into the folder is not enough.
- There are no unit tests. In-app tests live in `tests/`, one folder per test with a README (steps and expected results); add new ones there. The built-in TIPI has two test scripts: `tools/test-tipi-web.sh` (web UI) and `tools/test-tipi-xb.sh` (from Extended BASIC); see `docs/tipi.md`.

## Threads and timing (do not break)

- **CPU thread.** Runs on its own thread with a busy-wait (`Timing.delayUntil`). It keeps an **absolute schedule**: each instruction's `cycles` × 333 ns advances `instructionDispatchTime`.
  - If you need to stall the CPU (for example, a hardware READY wait), add the wait to `instruction.cycles`. Spinning in real time without doing that puts the CPU behind schedule and it races to catch up.
- **Pause then resume.** `resume()` while a pause is still stopping the run thread (it clears `isRunning` on the main queue as it exits) is remembered in `resumeAfterStop` and run from that exit block. Before, it did nothing, so the CPU stayed stopped while the UI showed it running, and with refresh stopped the Disk Explorer showed empty drives.
- **VDP render thread.** Started and stopped by the CPU's `resume()`/`pause()`. It renders frames on a fixed 60 Hz grid and spins per scanline with `Timing.spinUntil` (`VDPRenderClock` for pico9918-core; the built-in VDP has its own copy of the loop).
  - The CPU must keep executing instructions while scanlines render. Software polls VDP status mid-frame and changes VDP state on the fly.
  - Never put rendering, or any scanline wait, back on the CPU thread. That broke CPU/VDP timing, flooded the Slow Opcode stats, and distorted audio.
- **Finished frames.** The VDP publishes each one as a `CGImage` snapshot under `frameLock` (`latestFrame(ifNewerThan:)`). The UI never reads the live bitmap.
  - The render thread is stopped while paused, so anything that changes the screen while paused must publish a frame itself. `step()` does this through `stepFrame()`, and `reset()` publishes a frame.
- **Busy-waits are intentional.** Instructions need sub-microsecond timing. Sleep-based waits wake tens of microseconds late.
- **Audio:**
  - `TMS9919Sound` applies each write at the sample matching its host time, 40 ms behind, so bursty CPU timing turns into audible distortion (see `docs/audio.md`).

## Debugging the running app

These don't work:
- Device-interaction tools don't support macOS, and AppleScript and screencapture are blocked.
- The computer-use tools refuse menu items that read the clipboard (Paste to TI Keyboard), and `app_key` sends only some keys in the background. Type into the emulator with `app_type` on its keyboard text input instead (see **Pasting text**); hooks are rarely needed: cartridges open with `open -a` (see **Cartridges**).
- Pop-up and context menus can't be opened in the background. Launch with `open -g -a <built TiMac.app> --args -AutomationMenu YES` instead: pop-up pickers become radio groups, and an Automation menu (driven with `app_menu`) shows a state panel and holds joystick directions; alerts that only inform go to the panel and stderr, and Open/Save panels use a folder opened with `open -a`. See `docs/automation.md`.
- The scheme builds Release, so RunCodeSnippet fails and lldb Swift expressions can't see app types.
- The sandbox blocks `/tmp`, the app container, and `defaults write`, so external trigger files and preference keys don't work.

These do:
- The MCP server: launch with `--args -MCPServer YES` and use its tools (see `docs/mcp.md`): `type`, `read_screen`, `state`, `peek`/`poke`, `open`, `reset`, `pause`/`resume`/`step`, `screenshot`, `quit`, `wait_for_text`, `breakpoints`, `joystick`. Prefer it over screenshots, `app_type` and `open -g -a` for typing, reading the TI screen and memory, and opening files; `quit` it rather than `kill` (SIGTERM is ignored).
- A temporary, clearly marked hook in the emulator window's `onAppear` in `TiMacApp.swift`. It sets `KeyboardMatrix.shared.matrix[row][col]` directly and prints state, which you read with GetConsoleOutput. Remove the hook afterwards.
- Synthetic key events from such a hook. Build them with `NSEvent.keyEvent(with:...)` for the emulator window and queue them with `NSApp.postEvent(_:atStart:)`. The key handler takes press/release from the event type, and modifiers from `modifierFlags`. The emulator window must be key, and the app frontmost, for its key monitors to see them; `NSApp.activate(ignoringOtherApps:)` brings it forward.
- `sample <pid> 3` to profile threads. To measure main-thread idle, count the `__CFRunLoopServiceMachPort` samples.
- lldb Objective-C expressions with `@import AppKit;` on thread 1 for window and menu actions. Iterate over `[[NSApp windows] copy]`.
- Compile pure emulator logic standalone with `swiftc` plus stubs, in a scratch directory.
These help with tests:

- **Choosing a cartridge or disk in tests:** the Open panel can't be driven, so run `open -g -a <built TiMac.app> carts/<name>.rpk` (or `disks/<name>.dsk`, or several files; `-g` keeps it in the background). A cartridge at launch inserts at once. Otherwise an alert asks (and `app_click` can't press it, as it counts as another process), so launch with `-AutomationMenu YES`: cartridges then insert without asking, and disks go in the first empty drive.
- **Automated testing:** computer-use `app_type` into that AXTextArea types anything, in the background, with no hook. For example, ` 1` reaches TI BASIC from power-on. Tested: SHIFT, FCTN-3, FCTN-= (QUIT), `{{`, ALPHA ON, WAIT. The computer-use tools refuse menu items that read the clipboard, so they can't use Paste to TI Keyboard.
- **Use Extended BASIC, not TI BASIC.** It's much faster (line entry, LIST), and lists XB programs correctly. Swap in `carts/extended_basic.rpk` with `open -g -a` if another cartridge is inserted; use TI BASIC only when the test is about TI BASIC.
- **Extended BASIC's startup delay.** After choosing it from the menu, it first searches for `DSK1.LOAD` (about 5 s, with no keyboard scans). Put `{READY}` after the menu choice instead of a fixed wait.
- **No waits needed between lines.** `TextPaster` holds each key until the TI's keyboard scan has seen it (see **Pasting text** in `docs/input.md`), in turbo, so a key typed while the interpreter stores a line, or during a menu change, just waits. `" 1"` then a whole program reaches TI BASIC from the title screen with no `{WAIT}`. Turbo ends when the last key is seen, so `RUN` and `LIST` at the end run at normal speed. Use `{READY}` where the TI is busy or reads keys for itself: it waits until the keyboard is scanned steadily. For example ` 2{READY}` starts Extended BASIC and waits out its DSK1.LOAD search (XB scans once as it starts and discards that key), and `LIST{ENTER}{READY}RUN{ENTER}` keeps XB's LIST, which checks keys to pause, from eating the R.

To check interrupt delivery, print the byte at >8379 once a second. The console ISR increments it once per VDP interrupt, so it should grow by 60 per second (50 with Settings > Video at 50 Hz). The Automation State panel shows it; it refreshes twice a second, so readings step in 30s (25s at 50 Hz).

Parsec start sequence through the matrix: space (row 1, col 0), then "2" (row 4, col 1), then space at the Parsec title, then Q (row 6, col 5).

