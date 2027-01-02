# Library

The Library window (`docs/library.md`). Use TiMac Test on a **copy** of a few files of each kind, never the real library: adding, moving and removing change files.

## Setup

1. `tools/library-check/run.sh` passes.
2. Make a folder with `carts`, `FinalGROM99`, `disks`, `tapes` and `manuals`, each file in the same subfolder as in `library/`: Parsec and Tunnels of Doom (cartridge, manual, the MGAMES disks), Extended BASIC and Editor/Assembler cartridges, a C/D pair and a single `.bin`, an F18A demo, a disk with `LOAD`, one with option 5 programs, one with neither, a tape and a scanned manual.
3. Launch with `-MCPServer YES -AutomationMenu YES`, `open -g -a <app> <folder>`, then `library` with `use` and the folder's path. It is refused while the last folder is being scanned: check that `library` shows the copy's path before going on. TiMac Test opens and scans the folder it last used, so end with a copy, not the real library: a build with a newer index version locks the installed app out of it.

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
| 15 | Double-click a category in the sidebar, type a name, Return; again with Escape; by right-click; `scan` | Renamed below every kind's folder, subcategories, tags and sets kept, still selected; Escape changes nothing; the scan says nothing changed |
| 16 | `rename_category` to a name in use, a subcategory to `A-L`, to `COLLECT`, in capitals only, and one with an inserted disk | Refused, except for the capitals |
| 17 | Drag a category without subcategories onto another, onto a subcategory of a third, then onto the Categories heading; one with subcategories onto another; `scan` | Inside, beside, at the top level; refused; nothing changed |
| 18 | Drag one item, then several selected, onto a category; Move to Category… on a disk | Moved, tags kept; the list has the categories of every kind |
| 19 | Rename a category to small letters | It stays in alphabetical order |
| 20 | `read` while Parsec plays, with `-Debug YES` and Timing Stats open; `pause_reading`, relaunch | Slow Instructions and Slow Frame Renders as without reading; it goes on from the same page |
| 21 | `add_image` a cover with words and a photograph to an item, wait for the reading to end, then `search` for a word on the cover, for what the photograph shows, and for a caption | The item is found each time; its details show what was recognized; after `remove_image` it isn't found by it |
| 22 | Rename a collection that has folders below two kinds, one of them a package: double-click, and `rename_collection`; to a name in use, to `A`, in capitals only, and with one of its disks inserted; `scan` | Every folder is renamed, tags kept, still selected; the first two and the inserted one are refused; the scan says nothing changed |
| 23 | `move` all but one item of a collection with an empty subfolder and a `.DS_Store` to a category, then the last; `trash` the last item of another; again with a `.git/config` or a loose `x.c` in the folder; `scan` | The folder and the sidebar's row go with the last item, to the Trash; the folder stays while any file is in it |
| 24 | `add` a folder of console and card ROMs, one of them renamed to a plain `.bin` | None is offered; each is listed as left out, for the ROMs folder |
| 25 | Search for the name of a category with subcategories, of a subcategory, a collection and an accepted set; click each in the strip above the table; repeat with another sidebar row selected | Each is listed, the category once; its items are found; a click selects its sidebar row, shows everything in it and clears the search |
| 26 | In the review sheet, type the start of a category in small letters; a new one; nothing, then Tab; pick one from the arrow's list; Add without leaving the field | Completed in the category's own capitals; kept as typed; the old one comes back; picked; the file is in the category shown. Every field and arrow fits in the sheet |
| 27 | Add a zip with a cartridge, a disk, a manual and a file already in the library; tick **Link all**; **Category for All…**, type one; Add. Add one file alone | The set has the zip's name and all four, cartridge first, and isn't suggested again; the new files are in that category, the old one stays where it was. One file alone has no **Category for All…** |
| 28 | Right-click an item, **Add to Set…**, type the start of a set's name; again; a name no set has. Drag two items onto a set in the sidebar. Add one new file with **Add it to the set** and an existing name, then a wrong one | It is last in the set; nothing is added twice; an alert says there is no such set. Both join the set, and move nowhere. The file joins; with the wrong name the sheet says **No such set** and **Add** is off |
| 29 | Open a disk with only MDOS programs (`GENDEMO.dsk`), and an Infocom one with `INF` | The Geneve, a guess, and it runs from MDOS; the TI. Scanning an index of version 3 re-reads its disks |
| 30 | With the cartridges' category renamed from LANGUAGE to Language, select a disk, pick a **Cartridge** in its details, then Open | The language cartridges are listed, in any capitals, and no games; the one picked is inserted |
| 31 | On a TI-99/4A, add **Geneve 9640 GenMod** and **Geneve PFM 512** to a disk with MDOS programs, its PFM holding MDOS; Open; `return` | The GenMod, `A:\>` from the PFM with only that disk in; the TI-99/4A is back |
| 32 | Under **Settings** pick a favorite with a cartridge and a disk in DSK2 for a disk with `LOAD`, for a cartridge, and for a disk in a set; Open each; relaunch; remove the favorite, Open | The favorite's setup, its cartridge kept (or the item's, or the set's) and its DSK2; the choice is kept; refused, saying the favorite was removed |
| 33 | `add_image` a file named `Overlay - …` to an MBX game, without `name`; with the MBX Keypad window open, Open that game, one that needs the MBX without an overlay, then the first again and `return`; Open it, quit, relaunch | Its kind is MBX keypad overlay; the window shows it, then No overlay, then it again, then what was there before; still there after the relaunch |
| 34 | As in 32, a favorite saved with an overlay showing: pick it for an MBX game without an overlay, and for one with its own; apply the favorite by itself | The favorite's overlay; the game's own; the favorite's |

## Results

2026-12-27, macOS 27.3, M4 Max, on a 54-item copy: steps 1–11, 13, 14 and 20 passed. Also passed: SuperAMS, V9938, MBX, P-Code, Geneve and double-density items; a 64 MB video on the FinalGROM 99; a SuperAMS item with a Foundation card fitted (refused, nothing changed); a P-Code item with `ti99_pcode.zip` missing (refused); the catalog in Numbers; `tests/favorites` steps 1–4; replacing either of two versions with the same title.

Step 12: one disk was dragged from Finder onto the window; the other files went through **Add…** and the `add` tool, which share the code after the drop. **Not run:** a drag from Finder onto an item's pictures.

2026-12-28: steps 15 and 16 passed, except that right-clicking, and double-clicking a category that has subcategories, couldn't be done with background clicks (Return on the selected category starts the same editing). On a clone of the real library (9,451 items), renaming GAMES took 1 s and the next scan changed nothing.

2026-12-28: step 23 passed; step 22 passed, with Return on the selected collection in place of a double-click; step 21 passed (its caption only in `tools/library-check`); steps 17–19 passed, with drags in TiMac Test (18 on a clone of the real library); dropping onto a subcategory's row wasn't tried.

2026-12-28: step 25 passed. Step 24 passed; ROMs indexed by an earlier build left the index, their files stayed.

2026-12-28: step 26 passed, with these limits: the category in the app was set through accessibility, as TiMac Test was in the background (`videos` became VIDEOS, and Add filed it there). Typing a letter at a time, a new name, an empty field, Return and picking from the list were run on the same field in a small test window. The list opened in the app, but a background click couldn't pick from it.

2026-12-28: step 27 passed; also two loose files linked under a typed name in a new category, and a set offer that goes when only one is left ticked.

2026-12-28: step 28 passed, with **Add to Set…** pressed in the details of two selected items, as a right-click menu can't be opened in the background; the alert for a wrong name isn't shown in an automation launch, but nothing was added. Also passed: two new files and one already there added to an existing set by typing its name in the sheet.

2026-12-29: step 29 passed. Of 5,514 disks in the real library, 75 with MDOS programs are now guessed to need the Geneve.

2026-12-29: step 30 passed.

2026-12-29: steps 31 and 32 passed.

2027-01-01: steps 33 and 34 passed; the 13 items with an overlay and the 9 without in the real library each opened with the right one.

The real library, scanned read-only: 9,451 items, a second scan changed nothing, and no media file's size or date changed.
