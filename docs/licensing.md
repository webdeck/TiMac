# Licensing

The terms of the code and data the app is built from, and what each one requires if the app is distributed. Checked 2026-11-30 against the source headers, the package checkouts and the upstream repositories. This is a record of the terms, not legal advice.

The repository has no LICENSE file of its own, and the app shows no third-party notices yet (see **Open items**).

## Restrictive terms (act before releasing)

| Component | Where it's used | Terms | What it requires |
|---|---|---|---|
| UberGROM firmware (Tursi, github.com/tursilion/ubergrom) | `UberGROMBoard.swift` reimplements its behavior from the firmware sources | Tursi's own license ("Source License.txt"), not an open-source license. `main.c`: "Please contact me before distributing derived works or ports." Commercial use: contact first | Contact Tursi before releasing the app with UberGROM support. The board is a reimplementation of the firmware's behavior, not a code port, but it was written by reading the firmware. Cartridges that only *use* an UberGROM may be released without asking (credit requested) |
| Classic99 (Tursi, github.com/tursilion/classic99) | Behavior reference only: `addons/ubergrom.cpp` for `UberGROMBoard.swift`, and the SuperAMS mapper over 1 MB in `SAMSMemory.swift` (also js99er's behavior). Compared 2026-11-30 against `cpu9900.cpp`, `tivdp.cpp`, `9900dism.cpp`, `sound.cpp`, `keyboard.cpp`, `kb.cpp`, `ams.cpp`, `tipiDisk.cpp` and `ubergrom.cpp`: no shared code, comments or strings beyond the TMS9900 mnemonics. The follow-up "Add keyboard mapping from classic99" would copy Classic99's table, so it needs Tursi's permission or an independent mapping | Same notice as the firmware: contact before distributing derived works or ports; source "for your own use only"; commercial use, contact first. The GitHub repository has no LICENSE file, and its `source.txt` only points to the repository, so the manual holds the terms. The Classic99 manual (Licenses section; version 399.084, 28 October 2025) says: code not licensed otherwise is all rights reserved by Mike Brent (Tursi); redistributing or using it needs his written permission, and modified versions may not be distributed without permission. Its MAME-derived parts are BSD-3-Clause | Covered by the same contact as the firmware: ask for written permission, naming Classic99's `ubergrom.cpp` as a behavior reference. The manual says Classic99 supports the UberGROM "except for its recovery mode", the same scope as here |
| Gigacart (Tursi, github.com/tursilion/gigacart) | Named as the hardware `GigacartBoard` emulates; the behavior comes from MAME PR 16092 | `license.txt`: "NONE. No license is granted." Personal use only; no redistribution of the files or anything built from them | Nothing from that repository is copied into the app. Keep it that way; if the PR's code is ever ported, check the PR's own license |
| TI ROMs, cartridge and disk images | Loaded at run time from `roms/`, `carts/`, `disks/`, `FinalGROM99/` | Copyrighted by TI and others | Never commit or bundle them (already a rule in `CLAUDE.md`) |

## Copyleft

| Component | Where it's used | License | What it requires |
|---|---|---|---|
| MAME `ti_fdc.cpp`, `hfdc.cpp`, `ti99_dsk.cpp`, `mfmhd.cpp`/`mfm_hd.cpp`, `mecmouse.cpp`, TIPI (`tipi.cpp`) (Michael Zapf) | Ported into `TIDiskController.swift`, `MyarcHFDC.swift`, `TI99DiskFormats.swift`, `MFMHardDisk.swift`, `MechatronicMouse.swift`, `TIPIDSR.swift` | LGPL-2.1+ | The ported files stay under LGPL-2.1+. Because they're compiled into the app, a binary release must let users get the source of those files and rebuild with a modified version (publishing the app's source meets both). Keep the notices in the file headers |
| FinalGROM 99 (Ralph Benzinger, github.com/endlos99/finalgrom99) | `FinalGROM99Board.swift` ports the CPLD (`vhdl/src/basic.vhdl`) and the AVR loader (`avr/loader.c`); `FinalGROM99.rpk` bundles the TI programs assembled from `ti/` by `tools/make-finalgrom99-rpk.sh` | GPL-3.0 (software; the hardware is CERN OHL) | The bundled `.rpk` is GPL-3 code: ship or offer its source (the script pins the commit) with the license text. The board port is a derived work of GPL-3 code compiled into the app, which makes the app as a whole GPL-3 when distributed. Either release the app under GPL-3, or ask the author for other terms, or replace the port with a clean reimplementation. `basic.vhdl`'s header: "Copyright (c) 2017 Ralph Benzinger", GPL version 3 "or (at your option) any later version". `avr/loader.c` has no header, so the repository's GPL-3 applies |
| TIImageTool `Archive.java`, `LZW.java` (Michael Zapf, github.com/mizapf/tiimagetool) | `HFDC/TIArchive.swift` reads Archiver archives the way TIImageTool does | GPL-3.0-or-later (repository `LICENSE` is GPL-3; both files' headers say "version 3 of the License, or (at your option) any later version") | None while it stays a reimplementation. `TIArchive.swift` is not a port: it implements the archive layout and a standard prefix/suffix-table LZW decoder (235 lines, read only), not the Java classes' structure (`LZW.java` alone is 540 lines, with a compressor). Keep the credit in its header, and don't copy code from the Java files |
| TIPI Pi software stack (jedimatt42/tipi) | Bundled as the built-in TIPI's `Resources/TIPI/tipi` (separate Python processes) | GPL-3.0; its TI-99/4A software is under the Unlicense. Its `LICENSE.md` also credits the Dreamcodex fonts | Separate programs bundled alongside the app (aggregation): ship or offer the source of the exact checkout (`tipi/branch.txt`, `COMMIT`) with the GPL-3 text |
| xdt99 (Ralph Benzinger) | Bundled in `Resources/TIPI/xdt99`; also assembles the FinalGROM 99 `.rpk` | GPL-3.0 (`COPYING` is bundled) | Same as TIPI: offer the source of the tag in `build-tipi-runtime.sh` |

## Permissive

| Component | Where it's used | License | What it requires |
|---|---|---|---|
| MAME `sn76496.cpp`, `tms5220.cpp`/`tms5110r.hxx`/`tms6100.cpp`, `cassette.cpp`/`cassimg.cpp`/`wavfile.cpp` (tapes, `Cassette.swift`), `wd_fdc.cpp`, `flopimg.cpp`, `floppy.cpp`, `hdc92x4.cpp`, `fdc_pll.cpp`, `mm58274c.cpp`, `hxchfe_dsk.cpp`, `chd.h`/`chd.cpp` | Ported into the matching Swift files (see the table in `CLAUDE.md`) | BSD-3-Clause | Keep each file's copyright line; reproduce the notices and license text in the app's documentation |
| MAME `tms9901.cpp` (BSD-3-Clause), `samsmem.cpp`, `gromport/cartridges.cpp`, `ti99_4x.cpp` (LGPL-2.1+) (Michael Zapf) | `TMS9901CRU.swift`, `SAMSMemory.swift`, `RPKModule.swift`, `CartridgeBoards.swift` and `CassettePort.swift` (the cassette pins) follow their behavior and the `.rpk` format. No code is ported: they use none of MAME's names or structure (SAMS is a flat page table, not MAME's mapper and RAM chips; the boards are `CartridgeBoard` subclasses). Their headers name the MAME file and author | None while they stay reimplementations. A port from `samsmem.cpp` or `cartridges.cpp` would bring LGPL-2.1+ with it |
| pico9918-core (Troy Schrapel) | `Packages/PICO9918Core` | MIT | Include the copyright and license text |
| NWWebSocket (Pusher) | Package, and the adapted client in `TIPIWebSocketConnection.swift` | MIT | Include the notice |
| Bitmap, SwiftImageReadWrite (Darren Ford); swift-log-file, Pathman, Cdirent, Cglob (Jacob Williams); ErrNo (Neil Pankey); SwiftShell (Kåre Morstøl); SoundpipeAudioKit (AudioKit) | Swift packages and their dependencies | MIT | Include each notice |
| swift-log, swift-collections (Apple) | Swift packages | Apache-2.0 | Include the license, and any NOTICE file |
| SDL2, through SwiftSDL2 (Christian Treffs) | Statically linked from `SDL2.xcframework` | zlib | No notice is required in binaries; don't misrepresent the origin |
| Python (python-build-standalone) | Bundled in `Resources/TIPI/python` | PSF License (its `LICENSE.txt` is bundled) | Keep the bundled license |
| sha1 (clibs/sha1) | Built into TIPI's `libtipi_web` | Public domain | None |

## Open items

1. Contact Tursi about the UberGROM support (required by his terms) before any public release.
2. Decide how to handle the GPL-3 FinalGROM 99 board port: license the app under GPL-3, get other terms, or rewrite the port cleanly.
3. Add an acknowledgments screen or file in the app bundle with the notices above (BSD-3, MIT, Apache-2.0, LGPL, GPL), and a written offer or link for the GPL/LGPL sources.
