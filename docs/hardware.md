# Hardware emulated

Which source file emulates each component, where it was ported from, and the doc for it. Files are in `TiMac/Emulator/` unless noted.

| Component | File | Notes |
|---|---|---|
| TMS9900 CPU | `TiMac/Emulator/TMS9900CPU.swift`, `TMS9900Instruction.swift` | |
| Geneve 9640, GenMod and MEMEX | `GeneveBoard.swift`, `GeneveKeyboard.swift`, `TMS9995.swift`, `PFM512.swift` | MAME `geneve.cpp`, `genboard.cpp`, `memex.cpp` (LGPL-2.1+), `tms9995.cpp`, `genkbd.cpp`, `at29x.cpp` (BSD-3-Clause). `TMS9900CPU` runs the TMS9995 too, with its own timing; see `docs/geneve.md` |
| VDP | `VideoDisplayProcessor.swift`, `PICO9918VDP.swift`, `TMS9918AVDP.swift` | pico9918-core (TMS9918, TMS9918A, F18A, PICO9918, PICO9918 PRO, V9938) or the built-in Swift TMS9918A; see `docs/console-vdp.md` |
| TMS9919 sound chip | `TMS9919Sound.swift` | Derived from MAME `sn76496.cpp` |
| SID Master 99 | `SIDMaster99.swift`, `Packages/ReSIDfp` | A 6581/8580 SID at >5800, deselected by CRU >1000 and up, as MAME `peb/sidmaster.cpp`; the chip is libresidfp (GPL-2.0-or-later, submodule). See `docs/sid-master-99.md` |
| FORTi sound card | `FORTi.swift`, `TMS9919Sound.swift` | Four more TMS9919s at >8402/>8404/>8408/>8410 (sums write several), stereo 1+3 left, 2+4 right, as MAME `peb/forti.cpp`. See `docs/forti.md` |
| TMS5200/TMS6100 Speech Synthesizer | `TMS5220Speech.swift` | Ported from MAME `tms5220.cpp`, `tms5110r.hxx`, `tms6100.cpp` (BSD-3-Clause) |
| TMS9901 CRU | `TMS9901CRU.swift` | Interrupts and timer match MAME `tms9901.cpp` |
| Keyboard | `KeyboardMatrix.swift`, `KeyMap.swift` | Mac keys are remappable (Settings > Keyboard); see `docs/input.md` |
| Joysticks | `GameControllerJoysticks.swift` | Game controllers via the GameController framework |
| Mechatronics mouse | `MechatronicsMouse.swift` | From MAME `mecmouse.cpp`, with the adapter's flip-flop instead of MAME's axis swap; see `docs/input.md` |
| TI-99/4 IR handsets | `IRHandsets.swift` | MAME `handset.cpp` (LGPL-2.1+), corrected from the console ROM's handshake; see `docs/input.md` |
| Cassette decks CS1/CS2 | `Cassette.swift`, `CassettePort.swift` | From MAME `cassette.cpp`, `cassimg.cpp`, `wavfile.cpp` (BSD-3-Clause); wired as `ti99_4x.cpp`. See `docs/cassette.md` |
| TIPI DSR | `TIPIDSR.swift`, `TIPIWebSocketConnection.swift`, `TIPILocalServer.swift` | Talks to a TIPI over WebSocket, or runs the built-in one (see `docs/tipi.md`). The client is NWWebSocket's, adapted (MIT): the package drops empty messages, and TIPI sends an empty DIS/VAR record as a zero-length binary message, so the TI hung waiting for it. The package still supplies the `WebSocketConnection` protocols |
| SuperAMS (1, 2, 4, 8, 16 or 32 MB) | `SAMSMemory.swift` | Follows MAME `samsmem.cpp`; CRU >1E00, bit 0 = mapper registers at >4000, bit 1 = mapping mode. Over 1 MB, as Classic99 and js99er: see `docs/settings.md` |
| Myarc MEXP-1 128K/512K, Horizon RAMdisk 4000B | `MyarcMemory.swift`, `HorizonRAMDisk.swift` | MAME `myarcmem.cpp`, `horizon.cpp` (LGPL-2.1+); see `docs/memory-cards.md` |
| CorComp Memory Plus 256K/512K | `CorCompMemory.swift` | Not in MAME; inferred from its DSR (v3.1, v2.42) and board; see `docs/memory-cards.md` |
| Foundation 128K Memory Card | `FoundationMemory.swift` | Not in MAME; from its manual and DSR; see `docs/memory-cards.md` |
| PGRAM(+), HSGPL | `PGRAMCard.swift`, `HSGPLCard.swift`, `MM58167A.swift`, `AT29C040A.swift` | MAME `pgram.cpp`, `hsgpl.cpp` (LGPL-2.1+), `mm58167.cpp`, `at29x.cpp` (BSD-3-Clause); see `docs/memory-cards.md` |
| Nouspikel IDE card | `NouspikelIDE.swift`, `ATADrive.swift`, `RTCChips.swift`, `HFDC/IDEVolume.swift` | MAME `tn_ide.cpp` (LGPL-2.1+), `atahle.cpp`, `bq4847.cpp`, `bq48x2.cpp`, `rtc65271.cpp` (BSD-3-Clause); master/slave raw or CHD drives, 512K SRAM file, four clock chips. See `docs/ide.md` |
| WHT SCSI host adapter | `WHTSCSI.swift`, `NCR5380.swift`, `SCSIDevices.swift`, `CDImage.swift` | MAME `scsicard.cpp` (LGPL-2.1+), `ncr5380.cpp`, `nscsi/hd.cpp`, `cd.cpp` (BSD-3-Clause), plus block mode and EOP from MDOS's driver; hard disks and CD-ROMs (ISO, CUE, audio) at IDs 0–6, DSR 1.5 or 1.6b. See `docs/scsi.md` |
| CF7+ and nanoPEB | `CF7Card.swift`, `HFDC/CF7Volume.swift`, `RS232Card.swift` | CompactFlash volumes as DSK1–DSK3. Not in MAME; from the nanoPEB's VHDL and DSR source, and CFMGR's; the nanoPEB's serial port is `RS232Card.isNanoPEB`. See `docs/cf7.md` |
| P-Code card (UCSD p-System) | `PCodeCard.swift` | MAME `pcode.cpp` (LGPL-2.1+); see `docs/pcode-card.md` |
| RS232/PIO cards (up to two, >1300 and >1500) | `RS232Card.swift`, `TMS9902.swift`, `Serial/` | MAME `ti_rs232.cpp` (LGPL-2.1+) and `tms9902.cpp` (BSD-3-Clause); CorComp's and Myarc's versions aren't in MAME, from their DSRs; ports go to files, pipes, `/dev/cu.*`, TCP, null modem, loopback or an Epson FX-80 printer. See `docs/rs232.md` |
| Thermal Printer (sidecar, >1800) | `ThermalPrinter.swift`, `ThermalPaper.swift` | MAME `sidecar/thermal.cpp` (LGPL-2.1+), its paper stepper from `steppers.cpp`/`bitmap_printer.cpp` (BSD-3-Clause); jobs go to a Mac printer or PDFs. See `docs/thermal-printer.md` |
| Milton Bradley MBX | `MBX.swift`, `MBXConsole.swift`, `M6809CPU.swift`, `SP1000.swift` | Not in MAME; runs its firmware on a 6809, speech and recognition from the SP1000 data sheet and a recording; see `docs/mbx.md` |
| Memory map | `MemoryBus.swift` | Console ROM/GROM, 32K expansion, modules, and memory-mapped I/O at >8400–>9FFF |
| TI Disk Controller | `HFDC/TIDiskController.swift`, `WDFDC.swift` | Ported from MAME `ti_fdc.cpp` and `wd_fdc.cpp` (FD1771, WD2793, WD1773, WD1770/1772); shares the HFDC's drives, see `docs/disks.md` |
| CorComp Disk Controller, Rev A | `HFDC/CorCompDiskController.swift` | Ported from MAME `cc_fdc.cpp` (WD2793, Rev A WD1773, on-card 9901); shares the HFDC's drives |
| Myarc Disk Controller (DDCC-1) | `HFDC/MyarcDiskController.swift` | Ported from MAME `myarcfdc.cpp` (WD1770/WD1772); shares the HFDC's drives |
| SNUG BwG Disk Controller | `BwGDiskController.swift` | Ported from MAME `bwg.cpp` (WD1773, MM58274C clock); shares the HFDC's drives |
| SNUG EVPC | `EVPCCard.swift` | MAME `evpc.cpp` (LGPL-2.1+); part of the "TI-99/4A with EVPC" console, on the V9938. See `docs/console-vdp.md` |
| SGCPU (TI-99/4P) | `SGCPUBoard.swift` | MAME `ti99_4p.cpp` (LGPL-2.1+); its GROMs come from the HSGPL, set up by TiMac. See `docs/console-vdp.md` |
| TI-99/8 and Hexbus | `TI998Board.swift`, `ComputerBoard.swift`, `Hexbus.swift` | MAME `ti99_8.cpp`, `998board.cpp` (LGPL-2.1+), `hexbus.cpp` (BSD-3-Clause), on `TMS9995.swift`; shares `ComputerBoard` with the Geneve. See `docs/ti99_8.md` |
| HX5102 Hexbus drive | `HX5102.swift`, `I8272A.swift` | MAME `hx5102.cpp`, `tp0370.cpp`, `upd765.cpp` (BSD-3-Clause); on the TI-99/8's Hexbus, with its own TMS9995; shares the HFDC's drives. See `docs/hx5102.md` |
| Hexbus Interface (TI-99/4A, >1700) | `HexbusInterface.swift` | Not in MAME; from TI's DSR listing and the bus chip's data sheet; fitted with the HX5102. See `docs/hx5102.md` |
| Myarc HFDC | `HFDC/MyarcHFDC.swift`, `HDC9234.swift`, `MM58274C.swift` | Ported from MAME `hfdc.cpp`, `hdc92x4.cpp`, `fdc_pll.cpp`, `mm58274c.cpp`; drives and formats in `docs/disks.md` |
| Grommy2 | `Grommy2.swift` | Replaces the system GROMs (Erik Piehl); a Swift model of its documented behavior, not its firmware. Runs TePhOS 9t9. See `docs/grommy2.md` |
| StrangeCart | `StrangeCartBoard.swift` | Erik Piehl's ARM cartridge; a Swift model of its images (SC21 from the user's `firmware-*.bin` and flash image), mailbox at >7FF0, SCD1 folder, GRAM. No StrangeBASIC. See `docs/strangecart.md` |
| GRAM Kracker | `GRAMKracker.swift` | Ported from MAME `gromport/gkracker.cpp` (LGPL-2.1+). Sits in front of the cartridge slot (the inserted module is passed through); see `docs/gramkracker.md` |
| FinalGROM 99 cartridge | `FinalGROM99Board.swift` | Ports the cartridge's CPLD (`vhdl/src/basic.vhdl`) and microcontroller (`avr/loader.c`) from github.com/endlos99/finalgrom99, plus the 2.0 beta's prepared `.GCR`/`.GCS` images (github.com/hexbus/finalgrom99 `beta1`) |
