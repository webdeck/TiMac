# TI994A

A TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI.

## Hardware emulated

| Component | File | Notes |
|---|---|---|
| TMS9900 CPU | `TI994A/Emulator/TMS9900CPU.swift`, `TMS9900Instruction.swift` | |
| TMS9918A VDP | `TMS9918AVDP.swift` | |
| TMS9919 sound chip | `TMS9919Sound.swift` | Derived from MAME `sn76496.cpp` |
| TMS5200/TMS6100 Speech Synthesizer | `TMS5220Speech.swift` | Ported from MAME `tms5220.cpp`, `tms5110r.hxx`, `tms6100.cpp` (BSD-3-Clause) |
| TMS9901 CRU | `TMS9901CRU.swift` | |
| Keyboard | `KeyboardMatrix.swift` | |
| TIPI DSR | `TIPIDSR.swift` | Talks to a TIPI over WebSocket |
| Memory map | `MemoryBus.swift` | Console ROM/GROM, 32K expansion, modules, and memory-mapped I/O at >8400–>9FFF |

- **ROMs:** `TI994A/BIOS/` holds the console ROMs (`rom0`, `grom0`–`grom2`), `tipi.bin`, and the 32 KB speech ROM `spchrom.bin`.
- **Modules:** cartridges come from `FinalGROM99.bundle` and are chosen in the Module Picker. The last module loaded is restored at launch.
- **Reference:** MAME is the behavior reference. Before treating odd game behavior as an emulator bug, compare against MAME. For example, in Parsec FCTN-= does nothing until the ship crashes; MAME does the same.

## Build and run

- The `TI994A` scheme builds **Release**. Swift 5 language mode, default isolation is nonisolated, strict concurrency is minimal, deployment target macOS 14.6.
- The app is **sandboxed** (`com.webdeck.TI994A`, `TI994A.entitlements`).
- The project file lists files explicitly. Add new source or resource files through Xcode (or XcodeWrite) so they join the target. Copying a file into the folder is not enough.
- There are no tests.

## Threads and timing (do not break)

- **CPU thread.** Runs on its own thread with a busy-wait (`Timing.delayUntil`). It keeps an **absolute schedule**: each instruction's `cycles` × 333 ns advances `instructionDispatchTime`.
  - If you need to stall the CPU (for example, a hardware READY wait), add the wait to `instruction.cycles`. Spinning in real time without doing that puts the CPU behind schedule and it races to catch up.
- **VDP render thread.** Started and stopped by the CPU's `resume()`/`pause()`. It renders frames on a fixed 60 Hz grid and spins per scanline with `Timing.spinUntil`.
  - The CPU must keep executing instructions while scanlines render. Software polls VDP status mid-frame and changes VDP state on the fly.
  - Never put rendering, or any scanline wait, back on the CPU thread. That broke CPU/VDP timing, flooded the Slow Opcode stats, and distorted audio.
- **Finished frames.** The VDP publishes each one as a `CGImage` snapshot under `frameLock` (`latestFrame(ifNewerThan:)`). The UI never reads the live bitmap.
- **Busy-waits are intentional.** Instructions need sub-microsecond timing. Sleep-based waits wake tens of microseconds late.
- **Audio:**
  - `TMS9919Sound` synthesizes from live register state inside its SDL callback, so bursty CPU timing turns into audible distortion.
  - Speech has its own SDL device: 8 kHz, 64-sample buffers, synthesized in its callback, so the FIFO and status bits drain in real time.
  - Both use `TMS9919Sound`'s master volume. Speech is mixed at a gain of 0.5. MAME mixes speech at 0.50 against the sound chip at 0.75, so speech is meant to be the louder of the two.

## UI refresh design

- **Refresh driver.** `AppModel` (`@MainActor`) drives all UI refresh from a `CADisplayLink` on the main run loop. The refresh is synchronous: no Tasks fan out per model.
  - The emulator window refreshes every tick.
  - Explorer windows refresh at 20 Hz (`explorerRefreshIntervalNanoseconds`), and only while their window is open.
- **View models** are `@MainActor @Observable final` classes conforming to the `RefreshableViewModel` protocol.
  - `AppModel` owns exactly one instance per window, created lazily and registered once. Views reference these as `AppModel.shared.xViewModel`.
  - Never create a view model in a view initializer. That leaked registrations in the past.
- **Only publish real changes.** `@Observable` notifies on every assignment, even when the value is the same. Always write through `update(\.keyPath, to:)` in `RefreshableViewModel.swift`, which assigns only when the value differs.
- **Keep refresh separate from user edits.** View models use an `isRefreshing` guard so refresh writes don't trigger the `didSet` handlers that forward edits to the emulator. Edits only take effect while the CPU is paused.
- **Keep layout cheap.**
  - Hex values use `HexField`, which shows read-only `Text` while the CPU runs and an editable `TextField` only when paused. Live-updating `TextField`s were the largest main-thread cost.
  - Split views so each part reads only the model properties it shows:
    - `VDPRow` in `TMS9918AView`;
    - `MemoryRowView` (`Equatable`) in `MemoryPoolView`;
    - `TMS9900ResetButtons` in `TMS9900View`.
  - Don't put alerts inside a view body that refreshes at 20 Hz. The old `Alert(...)` API rebuilds an alert that's already on screen, which left its buttons unresponsive. Use `.alert(_:isPresented:actions:message:)` in a subview that reads no changing state.
  - Explorer windows have fixed content sizes (`fixedWindowContentSize`).
- **Measured cost.** Main-thread idle during Parsec gameplay:
  - emulator window only: about 89%;
  - with the VDP Explorer open: about 76%. The remaining cost is SwiftUI's per-update overhead.
  - Lowering that window's refresh rate is the next lever if it's ever needed.

## Speech synthesizer notes

- **Ports.** `MemoryBus` reads speech at >9000 and writes at >9400.
- **ROM bit order.**
  - The speech ROM shifts bits out LSB first, and the TMS5200 assembles them MSB first. So the CPU reads the ID byte >AA from a stored >55.
  - Dumps saved in CPU-visible bit order (first byte >AA) are bit-reversed on load.
  - If the ROM is missing, or speech is disabled in Settings, the console sees no synthesizer.
- **Full FIFO.** A write to a full Speak External FIFO waits up to 50 ms. The wait is returned as CPU wait cycles.
- **Reset.** `TMS9900CPU.resetInternal()` resets speech. The console's start-up code also sends the speech Reset command (>70).

## Settings

`SettingsModel` and `SettingsView` cover:
- 32K memory expansion;
- CPU turbo mode;
- master volume, with a 1397 Hz preview beep (the TI startup beep) mixed into the sound chip output;
- Enable Speech Synthesizer, on by default;
- TIPI;
- per-subsystem debug logging. Logs go to `~/Library/Logs`.

## Debugging the running app

These don't work:
- Device-interaction tools don't support macOS, and AppleScript and screencapture are blocked.
- The scheme builds Release, so RunCodeSnippet fails and lldb Swift expressions can't see app types.
- The sandbox blocks `/tmp`, the app container, and `defaults write`, so external trigger files and preference keys don't work.
- Synthetic NSEvents don't press TI keys, because `KeyboardMatrix` reads hardware key state through `CGEventSource.keyState`.

These do:
- A temporary, clearly marked hook in the emulator window's `onAppear` in `TI994AApp.swift`. It sets `KeyboardMatrix.shared.matrix[row][col]` directly and prints state, which you read with GetConsoleOutput. Remove the hook afterwards.
- `sample <pid> 3` to profile threads. To measure main-thread idle, count the `__CFRunLoopServiceMachPort` samples.
- lldb Objective-C expressions with `@import AppKit;` on thread 1 for window and menu actions. Iterate over `[[NSApp windows] copy]`.
- Compile pure emulator logic standalone with `swiftc` plus stubs, in a scratch directory.

Parsec start sequence through the matrix: space (row 1, col 0), then "2" (row 4, col 1), then space at the Parsec title, then Q (row 6, col 5).

## History

| Commit | Change |
|---|---|
| `be4a4bb` | Observation-framework migration (starting point) |
| `888d62f` | Synchronous display-link refresh; VDP render thread; frame snapshots; one view model per window |
| `8b44c9e` | Fixed window sizes; read-only fields while running; Debug checkbox moved |
| `f5fe8e0` | Speech synthesizer; volume slider; Reset alert fix |
| `08d6dbe` | VDP Explorer per-row observation; equatable memory rows |

### Possible follow-ups (not requested)

- Lower the VDP Explorer refresh rate to 10 Hz.
- Have the keyboard handler use the key event's own pressed/released state instead of `CGEventSource.keyState`.
- Add a separate speech volume control.
