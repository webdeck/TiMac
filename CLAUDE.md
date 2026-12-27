# TiMac

A TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI.

## Hardware emulated

| Component | File | Notes |
|---|---|---|
| TMS9900 CPU | `TiMac/Emulator/TMS9900CPU.swift`, `TMS9900Instruction.swift` | |
| Geneve 9640, GenMod and MEMEX | `GeneveBoard.swift`, `GeneveKeyboard.swift`, `TMS9995.swift`, `PFM512.swift` | MAME `geneve.cpp`, `genboard.cpp`, `memex.cpp` (LGPL-2.1+), `tms9995.cpp`, `genkbd.cpp`, `at29x.cpp` (BSD-3-Clause). `TMS9900CPU` runs the TMS9995 too, with its own timing; see `docs/geneve.md` |
| VDP | `VideoDisplayProcessor.swift`, `PICO9918VDP.swift`, `TMS9918AVDP.swift` | pico9918-core (TMS9918, TMS9918A, F18A, PICO9918, PICO9918 PRO, V9938) or the built-in Swift TMS9918A; see **VDP** below |
| TMS9919 sound chip | `TMS9919Sound.swift` | Derived from MAME `sn76496.cpp` |
| SID Master 99 | `SIDMaster99.swift`, `Packages/ReSIDfp` | A 6581/8580 SID at >5800, deselected by CRU >1000 and up, as MAME `peb/sidmaster.cpp`; the chip is libresidfp (GPL-2.0-or-later, submodule). See `docs/sid-master-99.md` |
| FORTi sound card | `FORTi.swift`, `TMS9919Sound.swift` | Four more TMS9919s at >8402/>8404/>8408/>8410 (sums write several), stereo 1+3 left, 2+4 right, as MAME `peb/forti.cpp`. See `docs/forti.md` |
| TMS5200/TMS6100 Speech Synthesizer | `TMS5220Speech.swift` | Ported from MAME `tms5220.cpp`, `tms5110r.hxx`, `tms6100.cpp` (BSD-3-Clause) |
| TMS9901 CRU | `TMS9901CRU.swift` | Interrupts and timer match MAME `tms9901.cpp` |
| Keyboard | `KeyboardMatrix.swift`, `KeyMap.swift` | Mac keys are remappable (Settings > Keyboard); see `docs/input.md` |
| Joysticks | `GameControllerJoysticks.swift` | Game controllers via the GameController framework |
| Mechatronics mouse | `MechatronicsMouse.swift` | From MAME `mecmouse.cpp`, with the adapter's flip-flop instead of MAME's axis swap; see **Joysticks** |
| TI-99/4 IR handsets | `IRHandsets.swift` | MAME `handset.cpp` (LGPL-2.1+), corrected from the console ROM's handshake; see `docs/input.md` |
| Cassette decks CS1/CS2 | `Cassette.swift`, `CassettePort.swift` | From MAME `cassette.cpp`, `cassimg.cpp`, `wavfile.cpp` (BSD-3-Clause); wired as `ti99_4x.cpp`. See `docs/cassette.md` |
| TIPI DSR | `TIPIDSR.swift`, `TIPIWebSocketConnection.swift`, `TIPILocalServer.swift` | Talks to a TIPI over WebSocket, or runs the built-in one (see `docs/tipi.md`). The client is NWWebSocket's, adapted (MIT): the package drops empty messages, and TIPI sends an empty DIS/VAR record as a zero-length binary message, so the TI hung waiting for it. The package still supplies the `WebSocketConnection` protocols |
| SuperAMS (1, 2, 4, 8, 16 or 32 MB) | `SAMSMemory.swift` | Follows MAME `samsmem.cpp`; CRU >1E00, bit 0 = mapper registers at >4000, bit 1 = mapping mode. Over 1 MB, as Classic99 and js99er: see **Settings** |
| Myarc MEXP-1 128K/512K, Horizon RAMdisk 4000B | `MyarcMemory.swift`, `HorizonRAMDisk.swift` | MAME `myarcmem.cpp`, `horizon.cpp` (LGPL-2.1+); see `docs/memory-cards.md` |
| CorComp Memory Plus 256K/512K | `CorCompMemory.swift` | Not in MAME; inferred from its DSR (v3.1, v2.42) and board; see `docs/memory-cards.md` |
| PGRAM(+), HSGPL | `PGRAMCard.swift`, `HSGPLCard.swift`, `MM58167A.swift`, `AT29C040A.swift` | MAME `pgram.cpp`, `hsgpl.cpp` (LGPL-2.1+), `mm58167.cpp`, `at29x.cpp` (BSD-3-Clause); see `docs/memory-cards.md` |
| Nouspikel IDE card | `NouspikelIDE.swift`, `ATADrive.swift`, `RTCChips.swift`, `HFDC/IDEVolume.swift` | MAME `tn_ide.cpp` (LGPL-2.1+), `atahle.cpp`, `bq4847.cpp`, `bq48x2.cpp`, `rtc65271.cpp` (BSD-3-Clause); master/slave raw or CHD drives, 512K SRAM file, four clock chips. See `docs/ide.md` |
| WHT SCSI host adapter | `WHTSCSI.swift`, `NCR5380.swift`, `SCSIDevices.swift`, `CDImage.swift` | MAME `scsicard.cpp` (LGPL-2.1+), `ncr5380.cpp`, `nscsi/hd.cpp`, `cd.cpp` (BSD-3-Clause), plus block mode and EOP from MDOS's driver; hard disks and CD-ROMs (ISO, CUE, audio) at IDs 0–6, DSR 1.5 or 1.6b. See `docs/scsi.md` |
| CF7+ and nanoPEB | `CF7Card.swift`, `HFDC/CF7Volume.swift`, `RS232Card.swift` | CompactFlash volumes as DSK1–DSK3. Not in MAME; from the nanoPEB's VHDL and DSR source, and CFMGR's; the nanoPEB's serial port is `RS232Card.isNanoPEB`. See `docs/cf7.md` |
| P-Code card (UCSD p-System) | `PCodeCard.swift` | MAME `pcode.cpp` (LGPL-2.1+); see `docs/pcode-card.md` |
| RS232/PIO cards (up to two, >1300 and >1500) | `RS232Card.swift`, `TMS9902.swift`, `Serial/` | MAME `ti_rs232.cpp` (LGPL-2.1+) and `tms9902.cpp` (BSD-3-Clause); ports go to files, pipes, `/dev/cu.*`, TCP, null modem, loopback or an Epson FX-80 printer. See `docs/rs232.md` |
| Thermal Printer (sidecar, >1800) | `ThermalPrinter.swift`, `ThermalPaper.swift` | MAME `sidecar/thermal.cpp` (LGPL-2.1+), its paper stepper from `steppers.cpp`/`bitmap_printer.cpp` (BSD-3-Clause); jobs go to a Mac printer or PDFs. See `docs/thermal-printer.md` |
| Milton Bradley MBX | `MBX.swift`, `MBXConsole.swift`, `M6809CPU.swift`, `SP1000.swift` | Not in MAME; runs its firmware on a 6809, speech and recognition from the SP1000 data sheet and a recording; see `docs/mbx.md` |
| Memory map | `MemoryBus.swift` | Console ROM/GROM, 32K expansion, modules, and memory-mapped I/O at >8400–>9FFF |
| TI Disk Controller | `HFDC/TIDiskController.swift`, `WDFDC.swift` | Ported from MAME `ti_fdc.cpp` and `wd_fdc.cpp` (FD1771, WD2793, WD1773, WD1770/1772); shares the HFDC's drives, see below |
| CorComp Disk Controller, Rev A | `HFDC/CorCompDiskController.swift` | Ported from MAME `cc_fdc.cpp` (WD2793, Rev A WD1773, on-card 9901); shares the HFDC's drives |
| Myarc Disk Controller (DDCC-1) | `HFDC/MyarcDiskController.swift` | Ported from MAME `myarcfdc.cpp` (WD1770/WD1772); shares the HFDC's drives |
| SNUG BwG Disk Controller | `BwGDiskController.swift` | Ported from MAME `bwg.cpp` (WD1773, MM58274C clock); shares the HFDC's drives |
| SNUG EVPC | `EVPCCard.swift` | MAME `evpc.cpp` (LGPL-2.1+); part of the "TI-99/4A with EVPC" console, on the V9938. See `docs/console-vdp.md` |
| SGCPU (TI-99/4P) | `SGCPUBoard.swift` | MAME `ti99_4p.cpp` (LGPL-2.1+); its GROMs come from the HSGPL, set up by TiMac. See `docs/console-vdp.md` |
| TI-99/8 and Hexbus | `TI998Board.swift`, `ComputerBoard.swift`, `Hexbus.swift` | MAME `ti99_8.cpp`, `998board.cpp` (LGPL-2.1+), `hexbus.cpp` (BSD-3-Clause), on `TMS9995.swift`; shares `ComputerBoard` with the Geneve. See `docs/ti99_8.md` |
| HX5102 Hexbus drive | `HX5102.swift`, `I8272A.swift` | MAME `hx5102.cpp`, `tp0370.cpp`, `upd765.cpp` (BSD-3-Clause); on the TI-99/8's Hexbus, with its own TMS9995; shares the HFDC's drives. See `docs/hx5102.md` |
| Hexbus Interface (TI-99/4A, >1700) | `HexbusInterface.swift` | Not in MAME; from TI's DSR listing and the bus chip's data sheet; fitted with the HX5102. See `docs/hx5102.md` |
| Myarc HFDC | `HFDC/MyarcHFDC.swift`, `HDC9234.swift`, `MM58274C.swift` | Ported from MAME `hfdc.cpp`, `hdc92x4.cpp`, `fdc_pll.cpp`, `mm58274c.cpp`; drives and formats below |
| Grommy2 | `Grommy2.swift` | Replaces the system GROMs (Erik Piehl); a Swift model of its documented behavior, not its firmware. Runs TePhOS 9t9. See `docs/grommy2.md` |
| StrangeCart | `StrangeCartBoard.swift` | Erik Piehl's ARM cartridge; a Swift model of its images (SC21 from the user's `firmware-*.bin` and flash image), mailbox at >7FF0, SCD1 folder, GRAM. No StrangeBASIC. See `docs/strangecart.md` |
| GRAM Kracker | `GRAMKracker.swift` | Ported from MAME `gromport/gkracker.cpp` (LGPL-2.1+). Sits in front of the cartridge slot (the inserted module is passed through); see `docs/gramkracker.md` |
| FinalGROM 99 cartridge | `FinalGROM99Board.swift` | Ports the cartridge's CPLD (`vhdl/src/basic.vhdl`) and microcontroller (`avr/loader.c`) from github.com/endlos99/finalgrom99, plus the 2.0 beta's prepared `.GCR`/`.GCS` images (github.com/hexbus/finalgrom99 `beta1`) |

- **Reference:** MAME is the behavior reference. Before treating odd game behavior as an emulator bug, compare against MAME. For example, in Parsec FCTN-= does nothing until the ship crashes; MAME does the same.
- **Finding TI-99 material:** https://arcadeshopper.com/ti99db/ is a search engine for TI-99 documents, disk images, cartridges and more. Try it first for manuals, data sheets and test software. Images found there must not be committed (see **Rules that apply everywhere**).

## Docs (read the one a task touches)

Details per area live in `docs/`. Read the file before working in that area, and keep it up to date instead of this one.

| Area | File |
|---|---|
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
| Automation launch flag (background-clickable pickers, Automation menu) | `docs/automation.md` |
| MCP server launch flag (`type`, `read_screen`, `state`, `peek`/`poke`, `open`, `load_object`, `open_window`/`close_window`, `ui`, `menu`, `alert`, `pasteboard`, `remove_cartridge`, `save_state`/`load_state`, `pause`/`step`/`step_back`, `load_interrupt`, `cycles`, `debug_log`, `speak_screen`, `favorites`, `screenshot`, `quit`, `wait_for_text`, `breakpoints`, `joystick`, `mouse`, `cru`, `sound` (with the SID and FORTi), `heatmap`, `speech`, `grommy2`, `gramkracker`, `gromcards`, `handsets`, `pcode`, `mdos`, `serial`, `thermal`, `mbx`, `strangecart`, `ramdisk`, `ide`, `scsi`, `cf7` tools) | `docs/mcp.md` |
| Licenses of ported code, packages and bundled tools; what a release needs | `docs/licensing.md` |
| Check for Updates (Sparkle), the appcast, making a release | `docs/updates.md` |
| Help > Report a Bug (the zip, `LogRing` stdout/stderr capture, prefilled GitHub issue) | `docs/bug-reports.md` |
| Possible follow-ups | `docs/follow-ups.md` |

## Rules that apply everywhere

- ROMs, cartridge images and disk images must never be committed (`roms/` and `FinalGROM99/` are git-ignored; ROMs and images were expunged from the history).
- `HFDC/` is compiled into the `TIFilePreview` extension too, except `CorCompDiskController`, `HDC9234`, `MFMHardDisk`, `MM58274C`, `MyarcDiskController`, `MyarcHFDC`, `TIDiskController` and `WDFDC`, so app-only code that uses the card goes outside that folder.
- Keep HFDC scheduler times whole nanoseconds (`MFMHardDisk` counts 100 ns cells by division).
- Explorer values editable only while paused must keep the same row size while running: follow the recipe under **Values editable while paused** in `docs/ui.md` (`HiddenTextFieldSizer`), and compare row frames paused and running. Tables and lists stay when empty (no placeholder swap).
- A new user-visible feature must be documented in `README.md` and tested in the running app (the MCP server, or computer use for things like Finder and Quick Look) before offering to commit it.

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

**Use the MCP server first, in the test build.** `tools/build-test-app.sh` builds "TiMac Test" (bundle ID `com.webdeck.TiMac.Test`, its own sandbox container, so test settings never touch the user's) into `build/test` and prints its path; test with that app, not the user's. Launch with `open -g -a <test TiMac.app> --args -MCPServer YES -AutomationMenu YES` (the automation flag lets `open` load files without confirmation alerts), then `open -g -a <test TiMac.app> carts` (or `disks`) once to grant the sandbox that folder. The repo's `.mcp.json` connects Claude Code; a headless run uses `claude -p '…' --mcp-config .mcp.json --strict-mcp-config --allowedTools mcp__timac`. Tools and details: `docs/mcp.md`.

| To | Use | Instead of |
|---|---|---|
| Type keys, a program, `RUN` | `type` (same `{…}` escapes as `app_type`; returns when the last key is seen) | `app_type`, matrix hooks |
| Wait for a program's output | `wait_for_text` on text the listing doesn't contain (`SUM 42`, not `SUM`) | `{WAIT}` guesses, polling screenshots |
| Read the TI screen | `read_screen`; `screenshot` for bitmap screens, sprites and colours | `app_screenshot` |
| Read registers, >8379, VDP state, scans per second | `state` | the Automation State panel, `onAppear` print hooks |
| Read or patch memory, VRAM, GROM, the Geneve's physical pages | `peek`; `poke` while paused | Memory/VRAM Explorer, hooks |
| Insert a cartridge, disk or tape | `open` (a path in the granted folder, such as `LANGUAGE/BASIC/extended_basic.rpk`; `carts`, `disks`, `tapes` and `FinalGROM99` are sorted by genre, so look up a bare name from a doc or test in the folder's `INDEX.tsv`; with `drive`, a folder as a disk) | `open -g -a <app> file` |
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

Fallbacks, for what the MCP tools don't cover (Finder, Quick Look, context menus, Open/Save panels without `-AutomationMenu`):
- **Automation menu** (`-AutomationMenu YES`): pop-up pickers become radio groups that background computer-use can click, an Automation menu (driven with `app_menu`) shows a state panel, alerts that only inform go to the panel and stderr, and Open/Save panels use a folder opened with `open -a`. See `docs/automation.md`.
- **Computer-use `app_type`** into the emulator's keyboard text input (an AXTextArea) types anything in the background. The computer-use tools refuse menu items that read the clipboard (Paste to TI Keyboard), `app_key` sends only some keys in the background, and pop-up and context menus can't be opened in the background.
- **A temporary, clearly marked hook** in the emulator window's `onAppear` in `TiMacApp.swift`, for state no tool shows. It can set `KeyboardMatrix.shared.matrix[row][col]` and print, which you read with GetConsoleOutput. Synthetic key events from such a hook: build them with `NSEvent.keyEvent(with:...)` for the emulator window and queue them with `NSApp.postEvent(_:atStart:)`; the window must be key and the app frontmost (`NSApp.activate(ignoringOtherApps:)`). Remove the hook afterwards.
- `sample <pid> 3` to profile threads. To measure main-thread idle, count the `__CFRunLoopServiceMachPort` samples.
- lldb Objective-C expressions with `@import AppKit;` on thread 1 for window and menu actions. Iterate over `[[NSApp windows] copy]`.
- Compile pure emulator logic standalone with `swiftc` plus stubs, in a scratch directory.

These don't work:
- Device-interaction tools don't support macOS, and AppleScript and screencapture are blocked.
- The scheme builds Release, so RunCodeSnippet fails and lldb Swift expressions can't see app types.
- The sandbox blocks `/tmp`, the app container, and `defaults write`, so external trigger files and preference keys don't work.

These help with tests:

- **Use Extended BASIC, not TI BASIC.** It's much faster (line entry, LIST), and lists XB programs correctly. `open` `LANGUAGE/BASIC/extended_basic.rpk` if another cartridge is inserted; use TI BASIC only when the test is about TI BASIC.
- **Extended BASIC's startup delay.** After choosing it from the menu, it first searches for `DSK1.LOAD`, with no keyboard scans. With DSK1 empty, `* READY *` comes 17 s after the menu choice with the HFDC, 10.5 s with the TI Disk Controller and 2 s with no controller, the same as in MAME, so a blank screen isn't a hang. Put `{READY}` after the menu choice instead of a fixed wait, and give `wait_for_text` a `timeout` of 30.
- **RXB 2026 never shows `READY`.** Its splash screen waits 11 s for a key, then it searches each drive for a LOAD program (blank for 15 s per empty floppy drive with the HFDC, flashing `* RXB *` between them) and starts over, as in MAME. Press space at the splash screen for its `>` prompt.
- **No waits needed between lines.** `TextPaster` holds each key until the TI's keyboard scan has seen it (see **Pasting text** in `docs/input.md`), in turbo, so a key typed while the interpreter stores a line, or during a menu change, just waits. `" 1"` then a whole program reaches TI BASIC from the title screen with no `{WAIT}`. Turbo ends when the last key is seen, so `RUN` and `LIST` at the end run at normal speed. Use `{READY}` where the TI is busy or reads keys for itself: it waits until the keyboard is scanned steadily. For example ` 2{READY}` starts Extended BASIC and waits out its DSK1.LOAD search (XB scans once as it starts and discards that key), and `LIST{ENTER}{READY}RUN{ENTER}` keeps XB's LIST, which checks keys to pause, from eating the R.
- **Without `-AutomationMenu`,** a cartridge opened after launch asks first (an alert background clicks can't press); one opened at launch inserts at once.

To check interrupt delivery, read >8379 (`state` shows it, or `peek` it) a second apart. The console ISR increments it once per VDP interrupt, so it should grow by 60 per second (50 with Settings > Video at 50 Hz).

F18A testing: GLASSWORK unlocks an F18A-class chip (F18A, PICO9918, PICO9918 PRO in Settings > Video) and leaves it unlocked, for the VDP Explorer's Enhanced, Palette, Status, GPU and Memory tabs. Cartridges > Insert FinalGROM99, then `type` `" 2{READY}"`, `B{READY}` (DEMOS), `B{READY}` (F18A) and `K` (GLASSWORK) in the browser; `read_screen` shows each list. The image is `FinalGROM99/DEMOS/F18A/glasswork-v4-8.bin`. If FinalGROM99 is already inserted, Insert is disabled. After a console reset the TI menu doesn't list GLASSWORK (its ROM has no `>AA` header). Either way, Cartridges > Reset FinalGROM99 brings back the browser; wait for `PRESS ANY KEY` (`wait_for_text`, or `{WAIT 3000}`) before typing `" 2"`, or the keys go in before the reset.

Parsec start sequence: `type` `" 2"`, then a space at the Parsec title, then `Q`. Through the matrix (a hook): space (row 1, col 0), "2" (row 4, col 1), space, then Q (row 6, col 5).

