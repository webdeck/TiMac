# FinalGROM 99

- **FinalGROM 99:** `FinalGROM99.rpk` (`TI994A/Resources/`, bundled with the app) uses the non-MAME PCB type `finalgrom99`. Its sockets hold the cartridge's own TI programs: `rom_socket` is the image browser, `grom_socket` the GROM 3 wrapper, and `help_socket` the help viewer. They're GPL v3, assembled from the FinalGROM's `ti/` sources by `tools/make-finalgrom99-rpk.sh`.
  - The modules folder chosen in Settings plays the SD card. The usual one is the repo's `FinalGROM99/` folder, which is git-ignored: cartridge images must never be committed (they were expunged from the history).
  - The real TI-side code runs unchanged. In menu mode the board builds the browser at >6000 and its 32-byte entries at >6A00, following `genMenu`.
  - The TI sends a selection as 12 bytes: a ROM write that moves into >7000 clocks one byte, `(offset >> 1) & >FF`. The board then loads the image (or changes folder, or loads the help viewer) inside that write. The time this takes is returned through `takeWaitCycles()` and added to the instruction's cycles, so the CPU's absolute schedule doesn't race.
  - The SRAM is 1 MB. GROM n lives at >F0000 + n × >2000. Banks switch on any ROM write: `(A7–A1) & mask`. RAM mode puts RAM at >7000 with its own bank, switched at >68xx; GRAM mode makes the loaded GROMs writable (`MemoryBus` passes GROM data writes to the module, at the address register less one).
  - Running programs can reload or dump images: `>99 OKFG99 >99`, then 12 bytes. Dump overwrites the files without changing their length, which is why the app's entitlement is user-selected **read-write**.
  - The card's file names are FAT 8.3 short names: names that fit become upper case, and longer ones become `PREFIX~N` (as reload programs expect). The `C`/`D`/`G` suffix rules apply to the short name.
  - Folder and autostart entries show the Mac's name, upper-cased for the browser's >20–>5F font.
  - Reset Console keeps the loaded image, as on hardware: the TI menu then shows that image's own entries. Reset FinalGROM99 runs `resetCartridge()` inside a full system reset, back to the browser.
  - The last image loaded is saved in UserDefaults: its folders and file by Mac name (`FinalGROM99LastSelectionFolders`, `FinalGROM99LastSelectionFile`) and the 12-byte selection (`FinalGROM99LastSelection`). On restore the file's current short name replaces the saved one, since `~N` names can shift as files are added. When the cartridge is restored at launch, `restoresLastSelection` makes the power-on reset reload that image; if it's gone, the browser starts. Every other `resetCartridge()` (Open Cartridge…, Reset FinalGROM99, a new folder) clears it.

## Settings > FinalGROM99

- FinalGROM99: the modules folder, stored as a security-scoped read-write bookmark (`FinalGROM99FolderBookmark`). Choosing a folder resets the FinalGROM 99 and the console. While another cartridge (or none) is inserted, the tab is disabled except for an Insert FinalGROM99 button; while it's inserted, a Reset FinalGROM99 button (same confirmation as the menu, `CartridgeModel.confirmReset`) is enabled when an image is running (`isFinalGROM99ImageLoaded`, updated by `refreshAllModels`);
