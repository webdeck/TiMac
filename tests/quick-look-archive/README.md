# Quick Look on Archiver archives

Covers `.arc` and `.ark` previews (`docs/disks.md`, **Quick Look**).

## Steps

1. Build the test app and make Quick Look use its extension (**Testing a Quick Look change** in `docs/disks.md`). If nothing starts, see **If no `TIFilePreview` process starts** there.
2. `qlmanage -p` a compressed `.arc`, an `.ark`, and a text file renamed to `.arc`.
3. Switch the normal extension back on (step 5 there).

## Expected

- Each archive shows its TIFILES name, type and sectors, a line about the archive, then its files with sectors, type and contents. The list matches the Disk Explorer's for the same archive.
- The renamed text file gets Quick Look's usual preview.
- `mdls -name kMDItemContentType` shows `cx.c3.arc-archive` for `.arc` and `com.webdeck.timac.archive` for `.ark` (once the app is registered).
