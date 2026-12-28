# Library

Window > Library (`⇧⌘L`): the cartridges, FinalGROM 99 images, disks, tapes, manuals and ROMs of one folder, indexed for searching, linked in sets, and opened with the hardware they need.

| File | What it does |
|---|---|
| `LibraryRules.swift` | Naming, kinds, categories, versions, zip names, search queries, CSV. No emulator |
| `LibraryHardware.swift` | Hardware rules, the cartridge a disk starts with, set suggestions. No emulator |
| `LibraryIndex.swift` | The SQLite index. No emulator |
| `LibraryScanner.swift` | Reads the folder into the index |
| `LibraryReader.swift` | Manuals' text and OCR. No emulator |
| `LibraryModel.swift` | The window's state, scanning, search, CSV export |
| `LibraryOpener.swift` | Open, Insert, Return to Previous Setup, sets, hardware answers |
| `LibraryAdder.swift` | Drops, zips, the review, duplicates, moving, removing |
| `LibraryImages.swift` | Pictures and Attach Screenshot |
| `LibraryView.swift`, `MCPLibraryTool.swift` | The window, and the `library` tool |

## The folder

- **One folder** (this repository's is `library/`, git-ignored) holds `carts`, `FinalGROM99`, `disks`, `tapes`, `manuals`, `roms` and `images`. Its bookmark is `LibraryFolderBookmark`, one of `EmulatorStateModel.localKeys`, so favorites and saved states don't carry it.
- **The folder is the category:** `disks/GAMES/RPG/x.dsk` is in GAMES/RPG. A letter range below it (`A-L`, `0-B`, or `S` below a two-part category) only splits a large one. `COLLECT/<name>` is a collection. Changing a category moves the file; everything else about an item (tags, notes, title, sets) is only in the index.
- **One item, several files:** the FinalGROM 99's C/D/G `.bin` files that differ only in the last letter. A folder of manuals with loose files in it (sources, pictures) is one *package*; PDFs and disks in it are also items of their own.
- **The index** is `Library.sqlite` in the folder: relative paths, so any copy of TiMac, and `sqlite3`, can read it. **It holds manuals' text, so never commit it.** Deleting it loses tags, notes, sets, answers about hardware, and image captions; a scan only brings back what the files say.

## Scanning

- Incremental, by size and date. A file that is gone but whose bytes turn up under another path was moved in Finder and keeps its tags, notes and sets; one that is just gone is listed under Missing.
- **A changed rule doesn't reach files already read.** To apply one to a whole library, clear what it made (`UPDATE items SET modified = 0`) and scan again: answers and edited titles stay.
- Rules are checked by `tools/library-check/run.sh`.

## Opening

- Opening is applying a favorite that isn't in the list (`docs/favorites.md`): the setup from before, its media ejected, the item's media and needed hardware put in. The first time, the setup is kept as `Previous Setup.tifavorite` in Application Support, for **Return to Previous Setup**, also after a relaunch. A second item starts from that setup too, so one item's hardware isn't left on for the next.
- **Hardware** is `detected` (a guess, enabled and reported as such), `confirmed` or `rejected`. Detecting never changes an answer. ROMs that are missing and CRU conflicts (`SettingsModel.cruConflict`) stop the opening before anything changes.
- **Disk controller:** kept if it reads every disk (`FloppyCompatibility.problems`), else the first that does; `.chd` goes in WDS1 on an HFDC, `.cf7` in a CF7+ or nanoPEB. IDE and SCSI images aren't opened from here.
- **A disk by itself** starts with Extended BASIC if it has a `LOAD` program, with Editor/Assembler if it only has option 5 programs, else with the cartridge that was in.
- **FinalGROM 99 images** go straight in as cartridges (`BinModule`) unless the item says otherwise or they are over its 32 MB limit; then `FinalGROM99Board.startSettings` has the card load the file.

## Adding

- `LibraryCollector` works on a background queue and copies nothing into the library: zips are unpacked in a temporary folder, and the review sheet lists what was found, unsure ones first. `addReviewed` then copies each file under a temporary name, compares the hash, and renames it.
- **Zip entries' names** are made plain file names part by part (`LibraryRules.safeName`), so `../x` stays in the folder. Four levels of nested zips, 1 GB an entry, 4 GB in all. ZIP64 and encrypted entries are listed as left out. `.rpk` files and zips of only `.wav` files stay whole.
- **Same bytes** as an item: not added, listed. **Same title and kind,** other bytes: Keep Both adds `(v1.2)` or the date to the file name, Replace puts the old file in the Trash and the new one takes over its tags, notes, sets and pictures (and gets the version or date in its name when another version has the plain one).
- Moving, replacing and removing an inserted file is refused: the drives write back to the path they opened.
- Known ROMs, by SHA-1 or MAME zip name, go to `roms/` itself. TiMac reads that folder at launch.

## Manuals' text

- A page's own text, else Vision's text recognition at 200 dpi, a page at a time, kept in `pages`. A search finds a manual once all its pages are in. It goes on from the same page after Pause Reading or a relaunch.
- About 4 scanned pages a second on an M4 Max. **The first page can take two minutes** in a newly built or updated app, while macOS prepares the recognition model (`ANECompilerService`). It runs at `.utility` priority: Timing Stats don't change while a game plays, and `.background` took three times as long.
- `tools/library-read.sh [folder] [minutes]` does the same without the app.

## From a shell

`tools/library-find.sh "tunnels of doom"` lists kind, path, title and where the file was copied from. It also takes an old path, such as `carts/ubergrom` (what docs and tests called a file before the library was sorted).

## Limits

- After a relaunch, Attach Screenshot to Library Item stays disabled until the Library window has been opened once: the index is only read then.
- The MCP `ui` tool walks every row, so `list` on a library of thousands takes a minute or more. Use the `library` tool, or clicks.
- Files are copied on the main thread, so the window waits while many large ones are added.
- Text recognition is set to English.
- Titles that are abbreviations (`fw_rabbit_trail`) aren't matched in suggestions: link those by hand.
