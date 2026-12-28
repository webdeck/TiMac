# Library

The Library window (`docs/library.md`). Use TiMac Test on a **copy** of a few files of each kind, never the real library: adding, moving and removing change files.

## Setup

1. `tools/library-check/run.sh` passes.
2. Make a folder with `carts`, `FinalGROM99`, `disks`, `tapes`, `manuals` and `roms`, each file in the same subfolder as in `library/`: Parsec and Tunnels of Doom (cartridge, manual, the MGAMES disks), Extended BASIC and Editor/Assembler cartridges, a C/D pair and a single `.bin`, an F18A demo, a disk with `LOAD`, one with option 5 programs, one with neither, a tape, a scanned manual and a ROM.
3. Launch with `-MCPServer YES -AutomationMenu YES`, `open -g -a <app> <folder>`, then `library` with `use` and the folder's path.

## Steps

| # | Do | Expect |
|---|---|---|
| 1 | `state`, then `scan` | Counts match `find`; the second scan says nothing changed |
| 2 | Tag a disk, move its file to another category in Finder, `scan` | 1 moved, tag kept |
| 3 | `search` for a title, a file inside a disk, and words from a scanned manual | Each finds its item |
| 4 | `export` | Every row has the same number of columns; a title starting with `=` has an apostrophe before it |
| 5 | `sets`, accept the Tunnels of Doom suggestion, `open` it | Cartridge in, disks in DSK1 and up, manual opens in the PDF app |
| 6 | `return`; again after opening something and relaunching | The setup from before the first `open` is back |
| 7 | Open the F18A demo from a setup with another VDP | VDP is an F18A, reported as a guess |
| 8 | Open the disks with `LOAD`, option 5 programs, and neither | Extended BASIC, Editor/Assembler, the cartridge that was in |
| 9 | Open a `.bin`; `finalgrom` on, open it again | A cartridge; then the FinalGROM 99 with that image loaded |
| 10 | `attach_screenshot` while an item runs, and after inserting another cartridge | Attached to the item; then refused, and the menu item is disabled |
| 11 | `add_image` twice, `move_image`, `move` the item, `remove_image` | Order changes, pictures stay with the item, the removed one is in the Trash |
| 12 | Drag onto the window: files, a folder, a zip in a zip, a zip with a `../` name, an encrypted zip, a copy of a file there, another version of one | Review lists them, unsure ones first; nothing is copied before Add; nothing lands outside the folder |
| 13 | Add another version with Keep Both, Replace and Skip | A dated or versioned name; the old one in the Trash with its tags on the new one; nothing |
| 14 | `move`, `trash` and Replace a disk that is in a drive | Refused: Eject it first |
| 15 | `read` while Parsec plays, with `-Debug YES` and Timing Stats open; `pause_reading`, relaunch | Slow Instructions and Slow Frame Renders as without reading; it goes on from the same page |

## Results

2026-12-27, macOS 27.3, M4 Max, on a 54-item copy: steps 1–11 and 13–15 passed. Also passed: SuperAMS, V9938, MBX, P-Code, Geneve and double-density items; a 64 MB video on the FinalGROM 99; a SuperAMS item with a Foundation card fitted (refused, nothing changed); a P-Code item with `ti99_pcode.zip` missing (refused); the catalog in Numbers; `tests/favorites` steps 1–4; replacing either of two versions with the same title.

Step 12: one disk was dragged from Finder onto the window; the other files went through **Add…** and the `add` tool, which share the code after the drop. **Not run:** a drag from Finder onto an item's pictures.

The real library, scanned read-only: 9,451 items, a second scan changed nothing, and no media file's size or date changed.
