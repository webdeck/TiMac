# TiMac

A TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI.

## Outside references

- **MAME is the behavior reference.** Before treating odd game behavior as an emulator bug, compare against MAME. For example, in Parsec FCTN-= does nothing until the ship crashes; MAME does the same.
- **Finding TI-99 material:** https://arcadeshopper.com/ti99db/ is a search engine for TI-99 documents, disk images, cartridges and more. Try it first for manuals, data sheets and test software. Images found there must not be committed (see **Rules that apply everywhere**).

## Docs (read the one a task touches)

Details per area live in `docs/`. Read the file before working in that area, and keep it up to date instead of this one.

| Area | File |
|---|---|
| Which file emulates each component, and the MAME source it came from | `docs/hardware.md` |
| Testing or debugging in the running app: which MCP tool for what, fallbacks, Extended BASIC and RXB startup, F18A and Parsec key sequences | `docs/debugging.md` |
| ROM sets, `BIOSStore`, the ROMs folder (Settings > ROMs) | `docs/roms.md` |
| Cartridges, `.rpk`, `.bin`, PCB boards, Gigacart, Module Explorer | `docs/cartridges.md` |
| FinalGROM 99 board, SD folder, selection restore | `docs/finalgrom99.md` |
| Grommy2 board, TePhOS 9t9 install, flash file | `docs/grommy2.md` |
| StrangeCart board, SC21 images, mailbox, SCD1 | `docs/strangecart.md` |
| GRAM Kracker (switches, pass-through, loader ROM, GRAM file) | `docs/gramkracker.md` |
| Disk controllers (FD1771, CorComp, Myarc DDCC-1, BwG, HFDC), disk formats, CHD, title bar lights, Quick Look | `docs/disks.md` |
| Folder disks (FIAD): a Mac folder in DSK/WDS drives, two-way copying, open-file detection, BASIC source, format refusal | `docs/folder-disks.md` |
| Disk Explorer (catalog, file decoders, import/rename/delete, sectors, track, log) | `docs/disk-explorer.md` |
| E/A option 3 and 5 programs straight into memory (linking, E/A utilities, start state), assembly and GPL symbols in the debugger | `docs/object-files.md` |
| Cassette tapes (CS1/CS2, `.wav`, Tapes menu, title bar cassettes) | `docs/cassette.md` |
| TIPI connection, `tools/tipi-to-chd.py` | `docs/tipi.md` |
| Console models (4A/4QI/EVPC/SGCPU/99/4), VDPs, pico9918-core, F18A | `docs/console-vdp.md` |
| Geneve 9640 (mapper, TMS9995 timing, PFM 512, GenMod, keyboard, mouse) | `docs/geneve.md` |
| TI-99/8 (mapper, timing, keyboard, Hexbus, what isn't fitted) | `docs/ti99_8.md` |
| HX5102 Hexbus drive (device names, second CPU, 8272A, limits), the TI-99/4A's Hexbus Interface and its corrected DSR (`tools/make-hexbus-rom.py`) | `docs/hx5102.md` |
| Pasting text, keyboard input, key map, ALPHA LOCK, key pacing, joysticks, mechatronics mouse | `docs/input.md` |
| UI refresh, view models, window size, full screen, memory edits, CRU Explorer | `docs/ui.md` |
| Interrupts (levels, INTREQ), 9901 timer, clock mode, IDLE, system reset | `docs/interrupts.md` |
| Sound chip and speech output, mixing, speech ports, ROM bit order, FIFO | `docs/audio.md` |
| SID Master 99 (selection, byte writes, reSIDfp package, voice mute) | `docs/sid-master-99.md` |
| FORTi sound card (decoding, shared sound timeline, stereo) | `docs/forti.md` |
| Settings tabs, SuperAMS sizes, `-Debug YES` flag, the test build | `docs/settings.md` |
| Myarc, CorComp and Horizon memory cards, PGRAM and HSGPL (CRU maps, DSR patch, RAMBO, NVRAM file) | `docs/memory-cards.md` |
| Breakpoints window, hooks, checks | `docs/breakpoints.md` |
| Heat Map (recording hooks, spaces, time range, minimap/detail) | `docs/heatmap.md` |
| GPL Explorer (the interpreter's fetch at >0078, GPL Step/Step Over, GPL PC breakpoints) | `docs/gpl-explorer.md` |
| MDOS Explorer (tables it reads, the call and return hooks, Step Over across tasks, call log, open files) | `docs/mdos-explorer.md` |
| Nouspikel IDE card (decoding, latches, ATA drives, clocks, SRAM file, volumes and partitions, Du2k/IDE DSR) | `docs/ide.md` |
| WHT SCSI card (decoding, DSRs, DMA and block mode, devices, CD images and audio) | `docs/scsi.md` |
| CF7+ and nanoPEB (decoding, volumes, mounts, CRU placement, nanoPEB serial) | `docs/cf7.md` |
| P-Code card, p-System disks, p-code disassembler, p-Code Explorer | `docs/pcode-card.md` |
| RS232/PIO cards, TMS9902, port connections, FX-80 printer, Serial Explorer | `docs/rs232.md` |
| Thermal Printer (latches, heat monoflop, paper stepper, jobs, window, End key) | `docs/thermal-printer.md` |
| Milton Bradley MBX (link protocol, keypad rate, SP1000, microphone, MBX cartridges, MBX Explorer) | `docs/mbx.md` |
| BASIC Explorer: TI BASIC, Extended BASIC, the TI-99/8's Extended BASIC II, the Geneve's ABASIC (memory layouts, line-start hooks, Step Line/Over/Statement, BASIC line and variable write breakpoints) | `docs/basic-explorer.md` |
| Saved states (`.tistate`, what's exact, media, PICO9918 limits) | `docs/save-state.md` |
| Favorites (contents, switching, `.tifavorite` files) | `docs/favorites.md` |
| Library window (folder and index, scan, hardware rules, sets, opening, adding, pictures, manuals' text) | `docs/library.md` |
| Automation launch flag (background-clickable pickers, Automation menu) | `docs/automation.md` |
| MCP server: every tool's arguments and replies, transport, adding a tool | `docs/mcp.md` |
| Licenses of ported code, packages and bundled tools; what a release needs | `docs/licensing.md` |
| Check for Updates (Sparkle), the appcast, making a release | `docs/updates.md` |
| Help > Report a Bug (the zip, `LogRing` stdout/stderr capture, prefilled GitHub issue) | `docs/bug-reports.md` |
| Possible follow-ups | `docs/follow-ups.md` |

## Rules that apply everywhere

- ROMs, cartridge images, disk images and `Library.sqlite` (it holds manuals' text) must never be committed (they live in `library/`, which is git-ignored; ROMs and images were expunged from the history).
- `HFDC/` is compiled into the `TIFilePreview` extension too, except `CorCompDiskController`, `HDC9234`, `MFMHardDisk`, `MM58274C`, `MyarcDiskController`, `MyarcHFDC`, `TIDiskController` and `WDFDC`, so app-only code that uses the card goes outside that folder.
- Keep HFDC scheduler times whole nanoseconds (`MFMHardDisk` counts 100 ns cells by division).
- Explorer values editable only while paused must keep the same row size while running: follow the recipe under **Values editable while paused** in `docs/ui.md` (`HiddenTextFieldSizer`), and compare row frames paused and running. Tables and lists stay when empty (no placeholder swap).
- A new user-visible feature must be documented in `README.md` and tested in the running app (the MCP server, or computer use for things like Finder and Quick Look) before offering to commit it.

## Build and run

- **Branches:** `main` is 2.0, `v1` is 1.x (fixes only, cherry-picked). Never merge one into the other. Releases: `docs/updates.md`.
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

Read `docs/debugging.md` before testing in the app: it says which MCP tool does what, and what doesn't work. The essentials:

- **Use the MCP server, in the test build,** not the user's app. `tools/build-test-app.sh` builds "TiMac Test" (its own sandbox container and settings) and prints its path. Launch it with `open -g -a <test TiMac.app> --args -MCPServer YES -AutomationMenu YES`, then `open -g -a <test TiMac.app> library/carts` (or `disks`) once to grant the sandbox that folder.
- **Find media by genre.** In `library/`, `carts`, `disks`, `tapes` and `FinalGROM99` are sorted by genre and `manuals` by subject; look up a bare name, title or old path with `tools/library-find.sh <words>`.
- **Use Extended BASIC without the `DSK1.LOAD` search** (`LANGUAGE/BASIC/extended_basic_noload.rpk`), which is much faster than TI BASIC and is at its prompt in 2 s, also where a test's steps say `extended_basic.rpk`. Put `{READY}` after the menu choice. When to use the original, and how to make the file again: `docs/debugging.md`.
- **Quit with the `quit` tool;** the app ignores SIGTERM.
