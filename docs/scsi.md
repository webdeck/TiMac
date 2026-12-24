# WHT SCSI host adapter

Western Horizon Technologies' SCSI card: an NCR 53C80, 64K of EPROM and 32K of SRAM, with hard disks and CD-ROMs at IDs 0–6 (the card is 7). References: MAME `bus/ti99/peb/scsicard.cpp` (LGPL-2.1+), `machine/ncr5380.cpp`, `bus/nscsi/hd.cpp` and `cd.cpp` (BSD-3-Clause), WHT's DSR sources (February 2001; the transfer bank's isn't included, so it was read from the ROMs), and MDOS's SCSI driver (`SCSIDMA2`) for block mode, which MAME doesn't have.

## Files

| File | What |
|---|---|
| `Emulator/WHTSCSI.swift` | The card: a `DSRMemoryPool`; CRU latch, decoding, DMA handshake, interrupt, activity, `explorerRows`, saved state |
| `Emulator/NCR5380.swift` | The controller as initiator, with the bus: arbitration, selection, phases, programmed I/O, DMA and end of DMA, interrupts |
| `Emulator/SCSIDevices.swift` | `SCSIDisk` (on `ATAImage`), `SCSICDROM`, their commands and sense data; `openSCSIDevice` picks one by extension |
| `Emulator/CDImage.swift` | ISO and CUE/BIN images: tracks, data and audio sectors |
| `MCPSCSITool.swift` | The MCP `scsi` tool |
| `Views/SettingsView.swift` | `SCSISettingsGroup` in Settings > Disks |
| `tools/scsi-check/run.sh` | Checks the controller, devices and CUE parser without the app; run it after changing them |

## Card

- **ROM and settings.** DSR 1.5 (`ti99_whtscsi.zip`, the default) or 1.6b (a loose file); see `docs/roms.md`. 1.6b differs in its version text and in bank 7, the transfer code. An AtariAge post says 1.6b kept a Geneve from booting. CRU >1000–>1F00, default >1200 or the first free one: the real switches go down to >0600, but the console doesn't scan those. The device names are SCS1–SCS8, SCS and WDS1–WDS8; the BASIC `CALL`s in WHT's software spec (`CDPLAY`, `FORMAT`…) are in neither ROM.
- **CRU out:** 0 card on, 1 SRAM on, 2 DMA handshake (READY), 3 end of process, 4 word transfers, 5 swap halves, 6 block mode, 8–10 EPROM bank (bit 10 the most significant), 12–14 SRAM bank. **In:** 0 IRQ, 1 DRQ, 2 READY, 3–7 switch SW2: block mode, SCSI ID (always 7), Geneve.
- **Decoding.** The controller is at >4FE0 (reads to >4FEF, writes from >4FF0), the SRAM at >5000 when on, and EPROM everywhere else; bit 5 swaps the halves. Without word transfers, odd addresses at the controller show EPROM. The SRAM has no battery.
- **DMA.** With DRQ, reading register 6 or writing register 0 transfers a DMA byte. Targets answer at once, so data is always ready. If software turns the handshake on with nothing to transfer, a real card holds READY and hangs the console; TiMac returns the register and logs it (never block the CPU thread). In a word transfer the end-of-process line applies to the second byte only.
- **Block mode** is used by DSR 1.6b only, and only with SW2-1 on (`TB 3`), which MAME calls "Driver LOAD/Parity enable". 1.5 never reads the switch and always uses programmed I/O.
- **INTA** on IRQ or DRQ, as MAME.
- **Geneve:** the switch at CRU bit 7 follows the console: the Geneve sends a word's even byte first, so end of process applies to the odd one. MDOS, booting and CRU addresses: `docs/geneve.md`.
- **Power-up** resets the bus, then waits with no timeout for the reset interrupt on CRU bit 0: without it the console hangs.

## Devices

- **Hard disks:** raw or uncompressed CHD images with 512-byte sectors. The volume layout is the IDE DSR's (`IDEVolumeFormat`), without a partition table; the DSR's sources agree (`getddr`, `allocate`). New SCSI Image shares `createIDEImage`. FORMAT UNIT succeeds without erasing.
- **CD-ROMs:** `.iso` (2048-byte sectors), or `.cue` with MODE1/2048, MODE1/2352, MODE2/2352 and AUDIO tracks. A CUE's files are looked up by name in the sheet's own folder only. The sandbox can't read them through the sheet, so `chooseCUEFolder` asks for the folder once; `insertSCSI` keeps a bookmark of it, also when no panel was needed. Eject by START STOP UNIT only stops the audio.
- **CD audio:** `SCSICDROM.mixAudio` from the sound callback, in stereo, silent and stopped while the CPU is paused.
- The DSR caches directories and sizes in its SRAM, so reset the console after swapping or editing a disk it has used.

## Calling the DSR

- Subprogram >1B sends any command: >834C bits 0–5 SCSI ID, bit 6 data in CPU RAM, bit 7 command in CPU RAM; >834D 1 to read; >834E command address, >8350 its length, >8352 data address, >8354 data length. It returns an error at >8350 and the SCSI status at >834A. The Editor/Assembler's `DSRLNK` can't call it: it keeps the name's length at >8354. A data length shorter than the target sends hangs the DSR, as it waits for the status phase.
- Subprogram >20 reads and writes sectors by ID; CD Commander and CD Manager use it for CDs. **The HFDC has a >20 too**, and the first card found gets the call, so with the HFDC at >1100 the SCSI card must be at >1000 for those programs ("DEVICE ERROR OR NO DATA CD-ROM" otherwise).
- CD Commander 1.4: viewing files, subdirectories and restoring TIFILES files to a floppy work. Copying a plain file fails with "CAN'T OPEN OUTPUT FILE": the program built the name `KSK2.` for `DSK2.`, without calling the SCSI card. Not explained yet.
- `tests/scsi/cdaudio.a99` plays, pauses, resumes and stops CD audio through >1B.
