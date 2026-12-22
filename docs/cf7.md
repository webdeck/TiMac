# CF7+ and nanoPEB

Jaime Malilong's CompactFlash adapters. Their DSR gives DSK1–DSK3, each holding one of the card's 400K volumes. Code: `CF7Card.swift` (the card), `HFDC/CF7Volume.swift` (volume format, also in the Quick Look extension), `RS232Card.isNanoPEB` (the nanoPEB's serial half), `ATADrive.swift` (the CF itself, shared with the IDE card), `MCPCF7Tool.swift`. Neither is in MAME. Sources: the nanoPEB's published DSR source and VHDL, its EEPROM dump, CFMGR's source, and ti99sim 0.16.0 as a reference for the CF7+ (GPL-2.0-or-later; no code copied).

## ROMs

Loose files in the ROMs folder, matched by SHA-1:

| Adapter | File | Used |
|---|---|---|
| CF7+ | `CF7A+ DSR.bin`, 8K (ti99sim's `cf7a+.bin`) | all of it at >4000 |
| nanoPEB version 1 | `NanoPEB EEPROM Dump.bin`, 128K | >8000–9FFF: disk DSR; >4000–4FFF: serial DSR |

The nanoPEB version 2 (16C550, `COM1`) isn't supported: no ROM dump is known.

## Decoding

| | CF7+ | nanoPEB |
|---|---|---|
| CF registers, read | >5E00–5EFF | >5F80–5FBF |
| CF registers, write | >5F00–5FFF | >5FC0–5FFF |

- Only odd addresses reach the CF. A12–A14 pick the register, A11 the control block.
- Reads in the write range touch nothing, so the 9900's read before a write is harmless.
- **16-bit mode** (SET FEATURES >81, and at power-up): each access moves a word and the TI gets its low byte. The DSRs use this, so a volume wastes every other byte of the card. **8-bit mode** (>01): two accesses per word, low byte first; `halfWord` holds the first. CFMGR uses it for IDENTIFY.
- IDENTIFY gives sectors per card in words 7–8 (high word first), as CompactFlash does and ATA disks don't: CFMGR's volume count (`ATADrive.isCompactFlash`).
- CRU bit 0 selects the card. The nanoPEB's reads back.
- CFMGR comes in a CF7+ build (its `CFMGS` polls >5E0F) and a nanoPEB build (>5F8F), which hangs on a CF7+. Both disks are named `VOL1`.
- CF2K picks its addresses by the device names it finds at CRU >1300: `RS232` means nanoPEB, `PIO` alone means CF7+. On TiMac's CF7+, which has no PIO, it stops with "DSR error 6", or with RS232/PIO card 1 fitted it says "(nanoPEB)" and stops the same way on leaving the help pages. Use it on the nanoPEB.

## Volumes

- Volume *n* (from 1), sector *s* is card sector `(n − 1) × 1600 + s`, its 256 bytes at even offsets. No partition table.
- Each is a floppy file system of 1600 sectors, one per allocation unit. The VIB always says 1600 sectors, but its geometry varies (on a real card: 1 side of 32 sectors, 2 of 9 and 2 of 20, by the tool that made the volume); nothing uses it. The unused odd bytes vary too (>00 or >E5).
- **Mounts**: volume 1's VIB at >14 holds >AA03 and three words, the volumes in DSK1–DSK3. The DSR writes 1, 2, 3 there when the marker is missing. Loading a disk into volume 1 keeps them.
- A volume saved as a file is a 400K sector dump, as `cf2dsk` makes. No floppy has 1600 sectors of this kind (20 per track don't fit), so the floppy drives refuse it. `TISectorDump.load` takes it as plain sectors, for Quick Look and Load Disk into Volume….

## CRU address and other cards

>1100 by default, as the real ones, whose utilities (CFMGR, XMOUNT) assume it. If that's taken, `SettingsModel.freeCF7CRU` picks the first free base. The card at the lowest address answers DSK1–DSK3.

- **Myarc HFDC and DDCC-1** set the top of VDP memory (>8370) to >37D7 at power-up without looking at earlier cards. A CF adapter below them then looks for its buffer header (>AA, top, its CRU base) forever, at the DSR's >423E loop. `cruConflict` refuses that. The TI and CorComp controllers chain correctly.
- The nanoPEB's serial half is always at >1300, so it conflicts with RS232/PIO card 1.

## nanoPEB serial port

`RS232Card` card 1 with `isNanoPEB`: the EEPROM's serial ROM at >4000, one 9902 at >1340 (device `RS232`), no second 9902 and no PIO. Bit 0 reads back; bit 1 enables the interrupt onto INTA; the other latch bits go nowhere. Connections, the Serial Explorer and saved states work as for the RS232 card (`SerialPorts.missingNote` marks the missing ports).

The nanoPEB's DSR sends a length byte before each record of a DISPLAY file, as the TI's does only for INTERNAL: in PRINT, the EEPROM's >4300 is JNE after the data type test, where INPUT (>423A) has JEQ. It's the ROM's own behavior, not the emulation's. A real `NANOPEB-F18 V1` does the same (2026-12-21): `PRINT #1:"HELLO"` to `RS232.BA=9600` sent >05, `HELLO`, >0D, >0A, in 7 bits with odd parity.

## Not modelled

The adapters' own 32K (use Settings > Memory), the nanoPEB's second 32K bank (>1102), and the CF7+'s PIO port, which its known DSR doesn't use. Physical cards: copy one to an image first (`dd`), since the app is sandboxed.

## Checks

A 256 MB card from a real nanoPEB, copied with `dd` (2026-12-21), has this layout: 313 volumes, 8 formatted, mounts at >14. On the emulated nanoPEB, Adventure and Tunnels of Doom loaded their data from it, its CFMGR reported 313 volumes, and a SAVE changed only the mounts, bitmap, file index and the file's own sectors.

`tools/cf7-check/run.sh` checks the volume format. In-app test: `tests/cf7`.
