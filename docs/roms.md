# ROMs

- **ROMs:** the app bundles none. `BIOSStore` (`Models/BIOSStore.swift`) reads MAME's ROM set zips from a folder the user chooses, kept as a read-only security-scoped bookmark (`BIOSFolderBookmark`). MAME's own `~/.mame/roms` works. The repo's top-level `roms/` folder is git-ignored and is the place for a local set: ROMs must never be committed (they were expunged from the history).
  - First launch (no bookmark), or a saved folder that's gone or whose zips no longer check out: the emulator window's `onAppear` runs `BIOSStore.chooseFolderAtLaunch` (an `NSOpenPanel` opened at `~/.mame/roms`, then an alert to choose again or quit) before resuming the CPU. Settings > BIOS shows each set's status and changes the folder; `MemoryBus.loadBIOS()` then reloads every ROM inside a system reset's `prepare`.
  - The zips are read into memory with `ZipArchive`, and each ROM is found by the SHA1 of its contents, whatever its name in the zip. `ti99_4a.zip` is required; without the others, speech, the HFDC or the TIPI has no ROM (the DSRs read >00/>FF, so the console finds no card).
  - `ti99_complete.zip` (MAME's TI-99 sets, each a zip inside it) also works: a set's own zip in the folder is read first, and the complete zip's copy is used when that one is missing or lacks the ROMs. Settings then shows "Found in ti99_complete.zip".
  - `ti99_4qi.zip`: `994qi_grom0.u29`, the 4QI's GROM 0 (its CPU ROM and GROMs 1–2 are the 4A's). `ti99_4.zip`: `994_rom_hb/lb.u610/611` and `994_grom0–2.u500–502`. Neither is required; without them Settings disables that console.
  - `ti99_4a.zip`: the console ROM as two 4K halves, `994a_rom_hb.u610` (even bytes) and `994a_rom_lb.u611` (odd), interleaved on load like ROM_LOAD16_BYTE; the 6K GROMs `994a_grom0.u500`–`994a_grom2.u502`. A 6K TMC0430 answers >1800–>1FFF with the OR of the bytes at >0800 and >1000 below, so the loader builds that part.
  - `ti99_speech.zip`: `cd2325a.vsm` and `cd2326a.vsm`, 16K each, joined into the 32K speech ROM. They're in chip bit order (first byte >55). `TMS5220Speech.loadROM()` swaps it under the speech lock, which the audio callback takes too.
  - `ti99_fdc.zip`: `fdc_dsr.u26` and `fdc_dsr.u27`, the TI Disk Controller's 8K DSR (4K each).
  - `ti99_ccdcc.zip`: `ccdcc_v89.u3` and `ccdcc_v89.u4`, the CorComp Disk Controller's 16K DSR (two 8K banks).
  - `ti99_ccfdc.zip`: `ccfdc_v89mg.u1` and `ccfdc_v89mg.u2`, the CorComp Disk Controller Rev A's.
  - `ti99_ddcc1.zip`: `ddcc1.u3`, the Myarc Disk Controller's 8K DSR (two 4K banks).
  - `ti99_hfdc.zip`: `hfdc_dsr.u34`.
  - `ti99_tipi.zip`: any of three DSRs, preferred in this order: a 2024 build (`roms/ti99_tipi.zip`, as `tipidsr.u2`), MAME's `tipidsr_2023.u2`, MAME's 2021 `tipidsr.u2`.
  - `ti99_myarcmem.zip`: `myarc512k_xb2_dsr.bin`, the Myarc MEXP-1's 8K DSR, patched in memory for the chosen CRU base (`docs/memory-cards.md`). Without it the Myarc choices are disabled.
  - Loose, not in a zip: `CorComp 256-512K v3.1 PEB firmware.bin` and `CorComp 256-512K v2.42 PEB firmware.bin`, the CorComp memory card's 16K DSRs (not in MAME). `ROMSet.corcompMem.isLoose`: `readLooseFiles` hashes every 16K `.bin` in the folder, so any file name works; one version is enough (`docs/memory-cards.md`).
  - `ti99_gkracker.zip`: `gkracker.bin`, the GRAM Kracker's 8K loader (`docs/gramkracker.md`). Without it the loader switch is disabled.
  - `ti99_pcode.zip`: `pcode_rom0.u1`, `pcode_rom1.u18` and `pcode_grom0.u11` to `pcode_grom7.u22`, the P-Code card (`docs/pcode-card.md`). Without all ten its switch is disabled.
  - Loose, not in a zip: `mbx_MM52664MBX-N_ROM.bin`, the Milton Bradley MBX's 8K firmware (not in MAME; `docs/mbx.md`). Without it the Joystick Port picker doesn't list the MBX.
