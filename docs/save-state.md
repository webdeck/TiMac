# Saved states

Emulator > Save State… (⌥⌘S) and Restore State… (⌥⌘O) write and read a `.tistate` file (Restore Recent State lists the last 20 saved or restored, `RecentFiles` `.state`, see `docs/disks.md`): the settings plus every chip's internal state, the F18A unlock included. Both need the CPU paused (the items are disabled while it runs). Code: `TiMac/Models/EmulatorStateModel.swift`, plus a `SavedState` extension in each component's own file. The Save panel's default name is the cartridge's, or the FinalGROM 99 image's menu name while one runs.

Other ways in:
- Finder double-click, or `AppDelegate.open` (the MCP `open` tool): `.tistate` is an exported type (`com.webdeck.timac.state`, Info.plist). Refused with an alert while running.
- MCP `save_state` / `load_state` (`docs/mcp.md`).

The SCSI card is saved as its CRU latches, SRAM, 5380 and any transfer under way (`SavedState.scsi`), with each device's sense data and a CD's play position; its images are media bookmarks, like the disks.

The CF7+ or nanoPEB is saved as its CRU select, transfer mode and drive registers (`SavedState.cf7`); its card image, like the disks, is a media bookmark and isn't copied into the file.

## Restore

1. Read and version-check the file. A bad or newer file shows an error and changes nothing.
2. Confirm ("Restore the state in …?"). Skipped with `-AutomationMenu YES`; refused while another modal is up.
3. End any paste (`TextPaster.stop()`): its held key is about to be released, and it would wait for it forever.
4. Write the saved settings over UserDefaults (they replace the user's, by design).
5. `resetSystem { SettingsModel.applySavedSettings() }`: console, VDP, memory, SAMS, TIPI, disk controller etc. as the settings say.
6. Reload the cartridge, disks and tapes from their bookmarks (`reloadFromDefaults()` on `CartridgeModel`, `DiskDrivesModel`, `TapeDecksModel`). FinalGROM 99 doesn't restore its last selection here: its board state does.
7. Restore each component, the CPU last (`decodeInstruction()`), and publish a frame.
8. Show one warning alert listing what didn't match (below), then carry on.

## File format

A binary plist (`PropertyListEncoder`) of `EmulatorSnapshot`: `version` (1; a newer file is refused), app version, date, `settings` (a plist `Data` of the filtered UserDefaults domain), `media` (path, size, modification date per media bookmark), console model, VDP type, for Quick Look the screen (`screen`, a PNG of the last finished frame) and the cartridge's name (`cartridge`; both optional, so older files still read), then one `SavedState` per component. The VDP's is opaque `Data` (`VideoDisplayProcessor.saveState()`), since the two VDPs differ.

## What is saved

- **Settings:** the app's UserDefaults domain, except per-Mac keys: the BIOS folder bookmark, Quick Look's disk preview folders, the Settings tab, window scale, breakpoints, `Debug`, `MCPServer`, `MCPPort`, `AutomationMenu`, and `NS*`/`Apple*`/`com.apple.*`/`com_apple_*` (window frames, SwiftUI state).
- **Media is referenced, not copied.** Of a `.bin` cartridge's C, D and G files, only the one opened is checked for changes. Disks and tapes are flushed (and cartridge RAM saved) before saving, so the files match the snapshot. On restore, a missing file leaves its drive empty and is listed; a file whose size or date changed (1 ms tolerance) is listed but used. A tape recording when saved shows as changed if the motor stopped since (a reset does), since that writes the recording out. The FinalGROM 99 and TIPI folders are bookmarks in the settings.
- **Exact:** CPU (PC, WP, ST, idle), RAM (>2000–3FFF, >8000–83FF, >A000–FFFF), GROM address and prefetch, the GRAM Kracker's 80K and W/P page (`MemoryBus.SavedState.gramKracker`; loading a state replaces its saved file too), the PGRAM's RAM and clock, the HSGPL's RAM and latches (its flash stays in its files; `docs/memory-cards.md`), the P-Code card's ROM bank and GROM state (`MemoryBus.SavedState.pcodeCard`, optional), the RS232/PIO cards' latches, 9902s and timers (`MemoryBus.SavedState.rs232Cards`, optional; their Mac connections aren't saved, `docs/rs232.md`), the Thermal Printer's latches, heat monoflop and paper stepper (`MemoryBus.SavedState.thermalPrinter`, optional; the paper and its job aren't saved), the Grommy2's mode, banks, shadow, command in progress and GRAM (`MemoryBus.SavedState.grommy2`; its flash stays in `flash.bin`, `docs/grommy2.md`), the active DSR, SAMS, the Myarc, CorComp, Foundation and Horizon memory cards (`MemoryBus.SavedState.myarcMemory`/`.corcompMemory`/`.foundationMemory`/`.horizon`, optional; the Horizon's NVRAM file is rewritten after a load), 9901 (bits, timer), sound (registers, counters, noise shifter; pending writes are applied first), speech (whole TMS5200/VSM state), the built-in VDP, cartridge banks and board state (UberGROM, FinalGROM 99 with its folder stack), FD1771 and TI Disk Controller, HFDC (HDC9234, clock chip, drives, pending timers by absolute expiry), cassette transport and position, TIPI registers and buffers, mechatronics mouse, the Geneve (`EmulatorSnapshot.geneve`, `docs/geneve.md`).
- **SID Master 99** (`EmulatorSnapshot.sid`, optional, only while the card is on): exact through reSIDfp's own `saveState` (oscillators, envelopes, filter), plus the chip, the select latch and the registers. Pending writes are applied first. A state from another libresidfp version (`libraryVersion`) replays the registers instead. Voice mutes aren't saved.
- **FORTi** (`EmulatorSnapshot.forti`, optional, only while the card is on): its four chips, each as the console chip (`TMS9919Sound.SavedState`; the clock counter is shared and taken from the console's). Pending writes are applied first. Mute/solo is not saved.
- **Explorer positions** (`TMS9900CPU.SavedState.gplPC`, `pcodeMemory`, `pcodeAddress`, optional): the GPL PC and the p-code instruction in progress, so the GPL and p-Code Explorers and the MCP `pcode` state show them right after a restore (before 2026-12-18 they were empty after a relaunch, or stale).
- **MDOS's open files** (`TMS9900CPU.SavedState.mdosFiles`, `mdosTask`, optional): the MDOS Explorer tracks them from system calls. A state without them shows no files opened before it, and nothing at all until MDOS runs a task.
- **MBX** (`EmulatorStateModel.mbx`, optional): the 6809, RAM with the trained words, PIA, ADC and SP1000. Loading plugs the MBX in or takes it out to match. Held keys, sticks and queued microphone sound aren't saved, nor is the 6809 time left over after an MBX step or breakpoint (a few microseconds).

## What is not exact

- **PICO9918 / F18A** goes through the public `pico9918_debug_*` API: reset, replay the GLASSWORK unlock (R57 = >1C twice) when unlocked, write VRAM/GPU RAM/palette, re-arm the GPU, set the 64 registers, GPU registers/status/PC, the VRAM address, render a frame, then the status registers. Lost: a half-written address or palette write and the read-ahead byte. The core's reset re-arms its splash, so the PICO splash overlay shows after a restore, as after Reset. A V9938 also keeps all its VRAM, port latches and command engine (`timac_v9938_save`, a copy of the core's struct without its last field, a diagnostics counter alpha 3 added, so states from TiMac 2.0 beta 1 to 4 still load; dropped with a message if a later core changes the size of the rest). States from before pico9918-core 2.0 hold the GPU's registers in the memory map at `gpuWP`; `savedGPURegisters` reads them.
- **TIPI** reconnects fresh; a message in flight is lost.
- **The clock chip** comes back with the saved time.
- **The keyboard matrix** isn't saved (keys come up released).
- **Mismatches warn and continue:** a console model whose ROMs aren't in the BIOS folder, or a VDP type that differs from the saved one (an edited file), starts from reset.

Tested: `tests/save-state`.
