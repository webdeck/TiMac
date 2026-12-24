# Folder disks (FIAD)

A Mac folder in DSK1–4 or WDS1–3. TiMac lays its files out as a real TI file system and gives that to the drive, so every controller, DSR and the Disk Explorer see an ordinary disk. While it's inserted, changes are copied both ways.

| File | What it does |
|---|---|
| `Emulator/FolderDiskFiles.swift` | Names, file formats both ways, blank disks |
| `Emulator/BasicTokenizer.swift` | BASIC source to a program and back (tokens from `TIFileDecoder`) |
| `Emulator/FolderSync.swift` | Builds the disk; compares disk and folder with a manifest of what each last looked like |
| `Emulator/FolderDisk.swift` | One inserted folder: when it's safe to compare, FSEvents, open-file detection |
| `Models/DiskDrivesModel.swift` | Insert, eject, first free drive, prompts |

`tools/folder-disk-check/run.sh` checks the first three without the app (names against `tools/tipi-to-chd.py`). In-app steps: `tests/folder-disks/`.

## The disk

- **Floppy:** a V9T9 sector dump in memory, in the smallest two-sided format the controller reads that fits: TI 40×9; CorComp and Myarc 40×18, 80×18; HFDC also 80×36.
- **Hard disk:** an uncompressed CHD in Caches/Folder Disks, made again at each insert, deleted at eject and (after a crash) at launch.
- **Subfolders:** any depth on a hard disk. On an HFDC floppy up to three, with only files in them. The TI, CorComp, BwG and Myarc DDCC-1 DSRs don't read directories (tested: `DSK1.DIR.FILE` fails on the DDCC-1), so they're left out, with a message.
- **Too big** is refused, with the reason. With the HFDC, TiMac offers WDS1–3. Files past 127 in one hard disk folder are left out, with a message.
- Hidden files, packages and symbolic links are skipped. The same folder, or one inside or around it, can't be in two drives.
- Changing the disk controller makes the floppies again.

## Files

| Mac file | On the TI | Saved back as |
|---|---|---|
| TIFILES or V9T9 header | its own type | the same |
| `.bas` `.xb` `.b99`, numbered lines | PROGRAM, or INT/VAR 254 when it's too big (Extended BASIC with 32K only) | text, or TIFILES if the listing wouldn't give the same program |
| other text (`.txt` `.cmd` `.a99` `.tb`…) | DIS/VAR 80 | text |
| anything else | DIS/FIX 128 | the same bytes |
| made by the TI | | TIFILES |

Names follow the TIPI: `.` becomes `/`, case is kept, long or non-ASCII names become 6 characters, a backtick and a code. BASIC source that can't be converted is DIS/VAR 80, and the message names the line.

## When it copies

Once a second, if either side changed and:

1. **the drive is idle:** a floppy's motor is off and it's saved (a Disk Explorer edit is saved here); a hard disk has been quiet for 1 s. The HFDC keeps a floppy motor on for some seconds, so allow about 8 s there;
2. **no TI file is open.** The DSRs keep an open file's descriptor record, and the bitmap or file index, in RAM and write them back over whatever is on the disk. On all four cards a file added while another was open got corrupted. `DiskController.hasOpenFiles` reads the DSRs' own records:

| Card | Where | Open |
|---|---|---|
| TI, CorComp, BwG | VDP buffers after the address in >8370, 518 bytes a file | first byte of the name isn't 0 |
| Myarc DDCC-1 | card RAM >1D8 + >108k | drive number 1–4, 7 bytes before the name |
| HX5102 | drive RAM >E1D2 + 518 bytes a file | first byte of the name isn't 0 |
| HFDC | buffer RAM >3D5E − >252k | >FF, or >FE once written to |

The TI's changes go first. If both sides changed a file, the TI's version keeps the name and the Mac's becomes `name (Mac copy).ext`. A file the TI deleted goes to the Trash after 5 s (some software deletes and rewrites a file to save it), or at eject.

## Formatting, sector editors and other raw access

Copying compares sectors, so it doesn't matter how they were written.

- **Write Track and Format Track fail** with nothing written (`refusesFormat` on `FloppyDrive` and `MFMHardDisk`). The WD chips report write protect; the HDC9234 reports a data error. Disk Manager 2 shows `DISK ERROR 44` (TI, CorComp), `14` (Myarc), `16` (HFDC). Myarc's MDM5 retries a hard disk forever, as it would with a dead drive, so TiMac shows a message for WDS drives; reset the console.
- **Sector writes** can't be refused, since saving a file is sector writes. If they leave a valid file system, the files that changed are copied. If it's halfway through a change, nothing is copied until it's valid again.
- **Another disk copied over it** (VIB changed or damaged, or all of two or more files gone at once): copying stops, the folder is left alone and ejected, and TiMac offers **Save as Disk Image…**. The same prompt appears if the last changes can't be copied at eject. Under automation the image goes to Application Support/Folder Disks.

## Limits

- Boot sectors and other data outside files are lost at eject.
- BASIC source can be loaded but not opened as DIS/VAR 80; use `.txt` for that.
- In BASIC source, `::` is always the statement separator (as Extended BASIC reads it). For TI BASIC's two print separators, write `: :`. Extended BASIC's keywords are always keywords.
- Text lines over 80 characters are split. The Mac file is only rewritten if the TI changes it.
- A saved state keeps the folder's location, not its files. Restoring it makes the disk again, so a file open at that moment may be read wrong.
- A folder TiMac can't write to is a write-protected floppy: SAVE gives `I/O ERROR 61`. In a WDS drive it can't be protected, so TiMac shows a message when the TI's changes can't be copied.
