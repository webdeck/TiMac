# Introduction

TiMac is a TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI. It requires macOS 14.6 or later and a Mac with Apple Silicon.

TiMac emulates the TMS9900 CPU, the TMS9918A video chip (and, through pico9918-core, the F18A, PICO9918, and PICO9918PRO), the TMS9919 sound chip, the TMS9901 CRU, the speech synthesizer, the cassette decks, the TI disk controller, the Myarc HFDC, SuperAMS memory, TIPI, joysticks, the Mechatronic mouse, and cartridges including the FinalGROM99, UberGROM, and Gigacart.

TiMac can emulate three different systems: The original TI-99/4 (using the TMS9918 video chip), the TI-99/4A, and the updated TI-99/4QI (which removed support for ROM-only cartridges.)

TI's ROMs, cartridges and disk images are copyrighted and are not included. See [docs/roms.md](docs/roms.md) for the ROMs TiMac needs.

## License

Copyright (C) 2026 WebDeck Software.

TiMac is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. See [LICENSE.md](LICENSE.md).

TiMac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

Some source files carry their own license, as their headers say:

- Files ported from MAME's LGPL code (listed below) remain under the GNU Lesser General Public License, version 2.1 or later.
- Files ported from MAME's BSD code remain under the BSD 3-Clause License.
- The UberGROM support (`UberGROMBoard.swift`) is derived from code by Tursi (Mike Brent) and is used with permission.

[docs/licensing.md](docs/licensing.md) has the full record of the terms.

## Acknowledgements

TiMac builds on the work of many people and would not be possible without their contributions to the community.  Thank you to the awesome TI community!

### MAME

[MAME](https://www.mamedev.org/) is TiMac's behavior reference, and much of its peripheral emulation is ported from MAME's source.

| MAME source | TiMac file | License | Copyright holders |
|---|---|---|---|
| `sn76496.cpp` | `TMS9919Sound.swift` | BSD-3-Clause | Nicola Salmoria |
| `tms5220.cpp`, `tms5110r.hxx` | `TMS5220Speech.swift` | BSD-3-Clause | Frank Palazzolo, Aaron Giles, Jonathan Gevaryahu, Raphael Nabet, Couriersud, Michael Zapf |
| `tms6100.cpp` | `TMS5220Speech.swift` | BSD-3-Clause | hap, Couriersud |
| `cassette.cpp`, `cassimg.cpp`, `wavfile.cpp` | `Cassette.swift` | BSD-3-Clause | Nathan Woods, Miodrag Milanovic |
| `wd_fdc.cpp` | `FD1771.swift` | BSD-3-Clause | Olivier Galibert |
| `flopimg.cpp` | `FloppyImage.swift` | BSD-3-Clause | Olivier Galibert |
| `floppy.cpp` | `FloppyDrive.swift` | BSD-3-Clause | Nathan Woods, Olivier Galibert, Miodrag Milanovic |
| `hdc92x4.cpp` | `HDC9234.swift` | BSD-3-Clause | Michael Zapf |
| `fdc_pll.cpp` | `HDC9234.swift` | BSD-3-Clause | Olivier Galibert |
| `mm58274c.cpp` | `MM58274C.swift` | BSD-3-Clause | Raphael Nabet |
| `hxchfe_dsk.cpp` | `HFEFormat.swift` | BSD-3-Clause | Michael Zapf |
| `chd.h`, `chd.cpp` | `CHDFile.swift` | BSD-3-Clause | Aaron Giles |
| `ti_fdc.cpp` | `TIDiskController.swift` | LGPL-2.1+ | Michael Zapf |
| `hfdc.cpp` | `MyarcHFDC.swift` | LGPL-2.1+ | Michael Zapf |
| `ti99_dsk.cpp` | `TI99DiskFormats.swift` | LGPL-2.1+ | Michael Zapf |
| `mfmhd.cpp`, `mfm_hd.cpp` | `MFMHardDisk.swift` | LGPL-2.1+ | Michael Zapf |
| `mecmouse.cpp` | `MechatronicMouse.swift` | LGPL-2.1+ | Michael Zapf |
| `tipi.cpp` | `TIPIDSR.swift` | LGPL-2.1+ | Michael Zapf |

TiMac also follows the behavior of MAME's `tms9901.cpp`, `samsmem.cpp`, `gromport/cartridges.cpp` and `ti99_4x.cpp` (Michael Zapf) without porting their code. The Gigacart support follows Jon Guidry's (hexbus) MAME pull request [16092](https://github.com/mamedev/mame/pull/16092), which also credits him with hardware observations and dump validation.

### TI-99/4A hardware and software

- **TMS9918**, **TMS9918A**, **F18A**, **Pico9918**, and **Pico9918Pro** by Troy Schrapel via the [pico9918-core library] (https://github.com/visrealm/pico9918-core).
- **UberGROM** and **Classic99** by Tursi (Mike Brent) ([harmlesslion.com](https://harmlesslion.com/)). `UberGROMBoard.swift` is derived from the UberGROM firmware and Classic99's `ubergrom.cpp`, used with permission. TiMac's SuperAMS over 1 MB follows Classic99 and js99er.
- **Gigacart** by Tursi, the hardware `GigacartBoard` emulates.
- **FinalGROM 99** by Ralph Benzinger ([github.com/endlos99/finalgrom99](https://github.com/endlos99/finalgrom99)), GPL-3.0-or-later, with the 2.0 beta's prepared-image support and menu from [github.com/hexbus/finalgrom99](https://github.com/hexbus/finalgrom99/tree/beta1), including /4 changes by Jon Guidry and Lee Stewart and QI changes by Jochen Buur. `FinalGROM99Board.swift` ports the cartridge's CPLD and loader, and the bundled `FinalGROM99.rpk` holds its TI programs.
- **TIPI** by jedimatt42 ([github.com/jedimatt42/tipi](https://github.com/jedimatt42/tipi)). The built-in TIPI bundles its Pi software (GPL-3.0; its TI-99/4A software is under the Unlicense), which credits the Dreamcodex fonts.
- **xdt99** by Ralph Benzinger ([github.com/endlos99/xdt99](https://github.com/endlos99/xdt99)), GPL-3.0, bundled with the built-in TIPI (tag 3.6.5).
- **TIImageTool** by Michael Zapf ([github.com/mizapf/tiimagetool](https://github.com/mizapf/tiimagetool)). `TIArchive.swift` reads Archiver archives the way TIImageTool does.

### Libraries

| Library | License | Copyright |
|---|---|---|
| [pico9918-core](https://github.com/visrealm/pico9918) | MIT | Copyright (c) 2021-2026 Troy Schrapel |
| [NWWebSocket](https://github.com/pusher/NWWebSocket) (also adapted in `TIPIWebSocketConnection.swift`) | MIT | Copyright (c) 2020 Pusher |
| [Bitmap](https://github.com/dagronf/Bitmap) | MIT | Copyright (c) 2024 Darren Ford |
| [SwiftImageReadWrite](https://github.com/dagronf/SwiftImageReadWrite) | MIT | Copyright (c) 2023 Darren Ford |
| swift-log-file, Pathman | MIT | Copyright (c) 2018-2019 Jacob Williams |
| Cdirent, Cglob | MIT | Copyright (c) 2018 Jacob Williams |
| ErrNo | MIT | Copyright (c) 2015 Neil Pankey |
| [SwiftShell](https://github.com/kareman/SwiftShell) | MIT | Copyright (c) 2014 Kåre Morstøl, NotTooBad Software |
| [SwiftSDL2](https://github.com/ctreffs/SwiftSDL2) | zlib | Copyright (c) 2019-2021 Christian Treffs |
| [SDL2](https://www.libsdl.org/) | zlib | Copyright (C) Sam Lantinga |
| [swift-log](https://github.com/apple/swift-log), [swift-collections](https://github.com/apple/swift-collections) | Apache-2.0 | Copyright Apple Inc. and the Swift project authors |

The built-in TIPI also bundles [Python](https://www.python.org/) (from python-build-standalone, PSF License) and these Python packages: Flask, Werkzeug, Jinja2, MarkupSafe, itsdangerous, click and idna (BSD-3-Clause); Flask-SocketIO, python-socketio, python-engineio, simple-websocket, wsproto, h11, anyio, blinker, watchfiles, jmespath, PyYAML and netifaces (MIT); bidict (MPL-2.0); Unidecode (GPL-2.0-or-later); and crccheck (GPL-3.0-or-later). Its `libtipi_web` uses the public-domain clibs/sha1.

### AtariAge TI-99/4A Computers Forums

Thank you to the members of the [AtariAge TI-99/4A Computers Forums](https://forums.atariage.com/forum/164-ti-994a-computers/) for their vast wealth of knowledge about all things Texas Instruments and their eagerness in helping others make the most of their TI computers. So many of my questions were answered there as I developed the emulator.

Special shoutouts to folks who answered a lot of my questions, including: Tursi, Gary from OPA, wave motion, PeteE, JasonACT, mizapf, and MarkB

### The TI-99/4A Tech Pages

The [TI-99/4A Tech Pages](https://www.unige.ch/medecine/nouspikel/ti99/titechpages.htm) are a phenomenal source of detailed technical information regarding the TI-99/4A and were considerably referenced to ensure the emulator is faithful to the original hardware.

### CaDD Electronics The Cyc

[The Cyc](https://caddelectronics.com/the-cyc/) is the most comprehensive collection of TI documentation and software, all fully licensed. Definitely worth the cost if you want to learn everything about Texas Instruments and the TI-99/4A ecosystem.

### Western Horizon Technologies TI-99/4A And Geneve Archive

[WHTech](https://ftp.whtech.com) is the definitive repository for all things related to the TI-99/4A and the Geneve 9640.

### History

The TI-99/4A was my first computer and was my 8th grade graduation gift from my parents.  For the year prior to receiving it, I learned how to code in BASIC using paper and pencil, and then spent my weekends at my local K-Mart where the TI sales rep kindly let me type in my programs and save them to cassette tape when nobody else was around.  My TI, expanded and eventually upgraded to a Geneve 9640, was my main computer up until college, and was my main source of income in high school.

Over 30 years ago, I attempted to write an emulator to run on a PowerPC Macintosh.  I got the emulation of the TMS9900 close to working, but there were bugs I couldn't figure out.  Eventually, it got shelved.

Fast-forward to 2024 and I decided to take a look at that code and reimplement it using Swift and SwiftUI.  With the help of the [TI community](https://forums.atariage.com/topic/360883-29-year-old-bug/), I finally found and fixed the bug in my original emulator.

Progress came in fits and starts, getting the CPU, VDP, CRU, sound, cartridges, memory map, and TIPI support implemented and working, and then I hit a wall due to lack of time to really dive in to learn speech or disk support.

Fast forward to the present.  After seeing the wild success people were having using Claude AI to create TI software, I decided to enlist its support in fleshing out the remaining functionality.  It is impressive how it has accelerated my development on this project.

### License texts

The BSD 3-Clause License, for the files above marked BSD-3-Clause:

> Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:
>
> 1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
> 2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
> 3. Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

The MIT License, for the libraries above marked MIT:

> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

The full Apache License 2.0 and GNU LGPL 2.1 texts are in [licenses/](licenses/) and in the app's About window; they are also at [apache.org/licenses/LICENSE-2.0](https://www.apache.org/licenses/LICENSE-2.0) and [gnu.org/licenses/old-licenses/lgpl-2.1.html](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html).

The complete source code of TiMac, including the LGPL files, is at [github.com/webdeck/TiMac](https://github.com/webdeck/TiMac).
