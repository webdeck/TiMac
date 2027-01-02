# Library

Window > Library (`⇧⌘L`): the cartridges, FinalGROM 99 images, disks, tapes and manuals of one folder, indexed for searching, linked in sets, and opened with the hardware they need.

| File | What it does |
|---|---|
| `LibraryRules.swift` | Naming, kinds, categories, versions, zip names, search queries, CSV. No emulator |
| `LibraryHardware.swift` | Hardware rules, the cartridge a disk starts with, set suggestions. No emulator |
| `LibraryIndex.swift` | The SQLite index. No emulator |
| `LibraryScanner.swift` | Reads the folder into the index |
| `LibraryReader.swift` | Manuals' text and OCR, pictures' text and subjects. No emulator |
| `LibraryModel.swift` | The window's state, scanning, search, CSV export |
| `LibraryOpener.swift` | Open, Insert, Return to Previous Setup, sets, hardware answers |
| `LibraryAdder.swift` | Drops, zips, the review, duplicates, moving, removing |
| `LibraryImages.swift` | Pictures and Attach Screenshot |
| `LibraryView.swift`, `MCPLibraryTool.swift` | The window, and the `library` tool |

## The folder

- **One folder** (this repository's is `library/`, git-ignored) holds `carts`, `FinalGROM99`, `disks`, `tapes`, `manuals` and `images`. Other folders in it, such as this one's `roms`, aren't looked at. Its bookmark is `LibraryFolderBookmark`, one of `EmulatorStateModel.localKeys`, so favorites and saved states don't carry it.
- **The folder is the category:** `disks/GAMES/RPG/x.dsk` is in GAMES/RPG. A letter range below it (`A-L`, `0-B`, or `S` below a two-part category) only splits a large one. `COLLECT/<name>` is a collection, listed under Collections; `COLLECT` itself isn't listed among the categories. Changing a category moves the file; everything else about an item (tags, notes, title, sets) is only in the index.
- **Renaming a category** (`renameCategory`) renames its folder below every kind's, letter ranges and collections with it, and changes the paths in the index in the same transaction, so nothing is read again. Refused: a name another category has (join them with Move to Category…), anything inserted from it, `COLLECT`, and names a scan would read as something else (`A-L` inside another category). The sidebar edits the name in place: right-click, or double-click through the list's `primaryAction`, which leaves single clicks to the selection.
- **Renaming a collection** (`renameCollection`) renames every folder of that name that the sidebar's row stands for, in `COLLECT` and in categories, below any kind; packages get the new title too, unless theirs was edited. Refused: a name another collection has in any capitals, a letter or range of letters, and anything inserted from it. It shares `moveFolders` with categories: all the folders move, or none.
- **An emptied collection:** after items are moved or removed, their collection's folder goes to the Trash if it and its subfolders hold no file but `.DS_Store`, `Icon` and `Thumbs.db` (`trashEmptyCollections`). Files that aren't listed, hidden ones too, keep it.
- **Dragging a category** onto another (or one of its subcategories) moves it in, onto the Categories heading out to the top level (`moveCategory`, the same steps as renaming). Refused: one with subcategories into another, as categories are two deep, and one out whose packages, collections or single-letter folders would be read as subcategories.
- **Dragging items** onto a category moves them there. The drag carries the item's number, not its file, which the window would offer to add.
- **One item, several files:** the FinalGROM 99's C/D/G `.bin` files that differ only in the last letter. A folder of manuals with loose files in it (sources, pictures) is one *package*; PDFs and disks in it are also items of their own.
- **The index** is `Library.sqlite` in the folder: relative paths, so any copy of TiMac, and `sqlite3`, can read it. **It holds manuals' text, so never commit it.** Deleting it loses tags, notes, sets, answers about hardware, and image captions; a scan only brings back what the files say.

## Scanning

- Incremental, by size and date. A file that is gone but whose bytes turn up under another path was moved in Finder and keeps its tags, notes and sets; one that is just gone is listed under Missing.
- **A changed rule doesn't reach files already read.** To apply one to a whole library, clear what it made (`UPDATE items SET modified = 0`) and scan again: answers and edited titles stay. Version 4 of the index did this for disks, for their MDOS programs. An older TiMac refuses an index with a newer version.
- Rules are checked by `tools/library-check/run.sh`.

## Opening

- Opening is applying a favorite that isn't in the list (`docs/favorites.md`): the setup from before, its media ejected, the item's media and needed hardware put in. The first time, the setup is kept as `Previous Setup.tifavorite` in Application Support, for **Return to Previous Setup**, also after a relaunch. A second item starts from that setup too, so one item's hardware isn't left on for the next.
- **Hardware** is `detected` (a guess, enabled and reported as such), `confirmed` or `rejected`. Detecting never changes an answer. ROMs that are missing and CRU conflicts (`SettingsModel.cruConflict`) stop the opening before anything changes.
- **A favorite's settings:** an item can name one (**Settings** in its details, `item_favorites` in the index, a table of its own so that the index's version, and older TiMacs, stay). Open then starts from the favorite's setup instead of the current one, with its media kept where the items don't go. Only confirmed hardware is turned on, but a controller that can't read the disks is still changed. In a set, the first item with one decides. Favorites are the app's, not the library's: one that isn't in the list stops the opening.
- **Keypad overlay** (`chooseOverlay`): the first picture of kind `keypadOverlay` among the items opened goes in `MBX.overlayBookmarkKey`, whether or not the MBX is needed. An item that needs the MBX and has none clears it: Bigfoot, Meteor Belt, Sewermania, Space Bandits and Superfly came without one and use the keypad's own top row. With a favorite, the favorite's stays instead. It is a kind of picture, not a setting of the item, so the index needs no new table; an older TiMac shows it as Other.
- **Geneve programs:** a disk with MDOS programs (`TIFileDecoder.mdosHeader`, the checks of MDOS's own loader) and nothing that starts on a TI is guessed to need the Geneve. Infocom disks have both, and stay TI disks. That keeps a GenMod if one is chosen. `genmod` and `pfm` are never guessed, only added by hand: `genmod` always opens on the GenMod, and `pfm` sets the boot ROM to PFM 512 (a PFM 512A stays), on a Geneve if no console is asked for. Whether the PFM has MDOS in it isn't checked.
- **Disk controller:** kept if it reads every disk (`FloppyCompatibility.problems`), else the first that does; `.chd` goes in WDS1 on an HFDC, `.cf7` in a CF7+ or nanoPEB. IDE and SCSI images aren't opened from here.
- **A disk by itself** starts with Extended BASIC if it has a `LOAD` program, with Editor/Assembler if it only has option 5 programs, else with the cartridge that was in.
- **FinalGROM 99 images** go straight in as cartridges (`BinModule`) unless the item says otherwise or they are over its 32 MB limit; then `FinalGROM99Board.startSettings` has the card load the file.

## Adding

- `LibraryCollector` works on a background queue and copies nothing into the library: zips are unpacked in a temporary folder, and the review sheet lists what was found, unsure ones first. The sheet's category field and Move to Category… are a `CompletingComboBox`, which completes in any capitals (`NSComboBox` alone wants them to match); the sheet's saves while typing, as clicking Add doesn't end the editing. `addReviewed` then copies each file under a temporary name, compares the hash, and renames it.
- **Linking while adding:** the sheet offers a set (off until ticked): a new one for two or more items, or the accepted one whose name is typed (`set(named:)`, any capitals; the first of several with one name), which even one item can join. The name starts after the one zip or folder dropped, else the cartridge or first item, and empty for one item. Added items go after those in the set, so DSK1 stays (`add(_:to:)`). Files already in the library join it by their existing items (`identicalItems`); skipped ones and pictures don't. It is saved before `updateSuggestions`, so the same set isn't suggested as well.
- **Zip entries' names** are made plain file names part by part (`LibraryRules.safeName`), so `../x` stays in the folder. Four levels of nested zips, 1 GB an entry, 4 GB in all. ZIP64 and encrypted entries are listed as left out. `.rpk` files and zips of only `.wav` files stay whole.
- **Same bytes** as an item: not added, listed. **Same title and kind,** other bytes: Keep Both adds `(v1.2)` or the date to the file name, Replace puts the old file in the Trash and the new one takes over its tags, notes, sets and pictures (and gets the version or date in its name when another version has the plain one).
- Moving, replacing and removing an inserted file is refused: the drives write back to the path they opened.
- **Console and card ROMs** aren't library items: Settings > ROMs lists them. A dropped one, known by its SHA-1 or MAME zip name (`isROM`), is listed as left out, as a `.bin` one would otherwise pass for a cartridge. Version 3 of the index drops the ones listed before.

## Manuals' text

- A page's own text, else Vision's text recognition at 200 dpi, a page at a time, kept in `pages`. A search finds a manual once all its pages are in. It goes on from the same page after Pause Reading or a relaunch.
- About 4 scanned pages a second on an M4 Max. **The first page can take two minutes** in a newly built or updated app, while macOS prepares the recognition model (`ANECompilerService`). It runs at `.utility` priority: Timing Stats don't change while a game plays, and `.background` took three times as long.
- `tools/library-read.sh [folder] [minutes]` does the same without the app.

- **Pictures** (`images/`) are read first, by the same reader: the words Vision recognizes, then its subject labels (`VNClassifyImageRequest`, precision 0.9), kept in `images.text`; NULL is unread. A search finds them, and their captions, in the `body` column with the item's manual text (`updateBody`). The labels are made for photographs: for a TI screen they are few and often wrong ("document", "chart"). The `library` tool's item details show what was recognized.

- **Names of categories, collections and sets:** an item is found by its category and collection (the index's `labels`) and by the accepted sets it is in (read from `sets`, so nothing has to be kept up to date). The categories, collections and accepted sets themselves are listed above the table (`rows(named:)`), whatever row is selected in the sidebar; a category stands for its subcategories.

## From a shell

`tools/library-find.sh "tunnels of doom"` lists kind, path, title and where the file was copied from. It also takes an old path, such as `carts/ubergrom` (what docs and tests called a file before the library was sorted).

## Limits

- After a relaunch, Attach Screenshot to Library Item stays disabled until the Library window has been opened once: the index is only read then.
- The MCP `ui` tool walks every row, so `list` on a library of thousands takes a minute or more. Use the `library` tool, or clicks.
- Files are copied on the main thread, so the window waits while many large ones are added.
- Text recognition is set to English.
- Titles that are abbreviations (`fw_rabbit_trail`) aren't matched in suggestions: link those by hand.
