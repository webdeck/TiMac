# Folder disks

A Mac folder in DSK1–4 or WDS1–3. See `docs/folder-disks.md`. First run `tools/folder-disk-check/run.sh`; it must print `All checks passed`.

Use the test build, the MCP server and a scratch folder: `work` with `prog.bas` (a few numbered lines), `notes.txt` (three lines), `blob.bin`, and `Sub/inner.txt`. Grant the sandbox its parent folder, then `open` `{"path": "work", "drive": "DSK1"}`. `LINPUT` and `INPUT` only work in a program, not at the prompt.

Last run: 2026-12-21.

## On each controller with DSK1, and the HFDC with WDS1

1. In Extended BASIC, `OLD DSK1.prog/bas`, `RUN`. Add a line and `SAVE` it: `prog.bas` is still text, with the line. `SAVE DSK1.NEWONE`: a TIFILES file.
2. A program that copies `notes/txt` to `OUT` (DIS/VAR 80), appends to `notes/txt` and deletes `blob/bin`: the folder matches within about 12 s, and `blob.bin` is in the Trash.
3. On the Mac, edit `notes.txt`, add `added.bas`, rename `OUT`, delete `NEWONE`. After 5 s the TI sees all four.
4. A program that opens `notes/txt` and waits for a key. Edit `notes.txt` on the Mac meanwhile: the program reads the old text, and the new text after it closes the file. The same with an output file: it reaches the Mac only once closed.
5. Reset with a file open, then edit it on the Mac: the TI reads the new text.
6. Disk Manager 2, Initialize New Disk: an error, the folder unchanged, `OLD DSK1.prog/bas` still works. On WDS1, MDM5 (Utility, Format, Hard; the code is `FORMAT`): TiMac's message, the folder unchanged.

## Once

1. Append on the TI while the file changes on the Mac: `notes.txt` has the TI's version, `notes (Mac copy).txt` the Mac's.
2. Navarone Disk Fixer: write sector 1 to a free sector (nothing changes), then to sector 0: ejected, folder unchanged, **Save as Disk Image…** saves what was on the disk; Cancel in the panel returns to the question.
3. Rename a file in the Disk Explorer while paused: the folder follows. A file added on the Mac appears in the catalog.
4. Drag a folder from the Finder onto the emulator window: first free drive. With all full, it asks. Too big for a floppy: a WDS drive. No controller: says so.
5. A folder with 130 files, one over 1.44 MB, and one with nested folders in DSK1 are refused with the reason. The same folder in a second drive is refused.
6. Change the controller in Settings with a folder inserted: no compatibility warning, and the disk has the new card's size.
7. Save and restore a state, quit and relaunch: the folder is still inserted.
8. A read-only folder (`chmod a-w`) and a read-only `.dsk` in DSK1, also with the HFDC: `SAVE` gives `I/O ERROR 61`, `OLD` works.
9. A `.bas` file of about 20 KB loads, runs and saves in Extended BASIC. `prog/bas` loads and saves in TI BASIC.
10. An ordinary `.dsk` and `.chd` still load, save and eject.
