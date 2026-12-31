# Tests

In-app tests, run by hand or with the computer-use tools against a built TiMac (see `docs/debugging.md` and `docs/automation.md`). There are no unit tests. Each folder has a README with the steps and expected results.

| Test | Covers |
|---|---|
| `9901-mask-writes/` | 9901 writes to CRU bits 1–15 set masks only, never the shared P pins (`docs/interrupts.md`) |
| `ti-acid/` | The TI-ACID cartridge's 206 CPU, 9901, GROM, VDP, SAMS, speech and instruction timing checks, with the failures expected on each VDP (`docs/interrupts.md`, `docs/console-vdp.md`) |
| `access-timing/` | Cycles of a `MOVB` to RAM and the VDP, sound, speech, GROM and P-Code GROM ports, against a real console (`docs/interrupts.md`, `docs/audio.md`, `docs/pcode-card.md`) |
| `bin-cartridges/` | `.bin` cartridges: C/D/G sets, bank order, cartridge RAM kept, folder access, headerless files (`docs/cartridges.md`) |
| `miniwriter/` | Miniwriter III+ cartridge's parallel port: II or III title, printing from every version, PDF, null modem, saved state (`docs/cartridges.md`) |
| `bug-report/` | Help > Report a Bug…: required fields, zip contents, SHA-1, home folder redacted, state reloads (`docs/bug-reports.md`) |
| `breakpoints-export-import/` | Breakpoints window Export… and Import…: round trip, replace, bad file (`docs/breakpoints.md`) |
| `gpl-disassembly/` | GPL disassembly in the GROM Explorer and the Module Explorer's GROM banks; TMS9900 for ROM banks; the disassembly arrows (`docs/ui.md`) |
| `keyboard-settings/` | Settings > Keyboard: key map, ALPHA LOCK, Paper Feed; the Cartridges tab and the resizable Settings window (`docs/input.md`) |
| `settings-file-buttons/` | File and folder settings: Choose…, Choose New… and Reveal in Finder (`docs/settings.md`) |
| `mcp-server/` | The `-MCPServer` flag: protocol replies, `type`, `read_screen`, `state` (`docs/mcp.md`) |
| `paste-994/` | Pasted keys from power-up: the TI-99/4's title screen, menu and TI BASIC, and a 4A/4QI regression (`docs/input.md`) |
| `updates/` | Sparkle update from 1.0 to a beta through a local feed: betas hidden by default, install and relaunch (`docs/updates.md`) |
| `abasic-explorer/` | BASIC Explorer on a Geneve with ABASIC 4.06, 4.08 and 4.09: steps, breakpoints, edits, sprites, Status, saved files, a second task (`docs/basic-explorer.md`) |
| `gpl-explorer/` | GPL Explorer: GPL PC tracking, Step, Step Over a CALL, the GPL PC breakpoint, MCP `state` (`docs/gpl-explorer.md`) |
| `tipi-mouse/` | TIPI mouse: motion and buttons through TIPI message `>20`, with joysticks and the Mechatronics mouse (`docs/tipi.md`) |
| `mechatronics-mouse/` | Mechatronics mouse on a Geneve in GPL mode and on a TI: both axes, both buttons, joysticks after switching back (`docs/geneve.md`, `docs/input.md`) |
| `corcomp-fdc/` | CorComp Disk Controller and Rev A: SSSD to 80-track DSDD saves, HD warning and failure, head step switches, saved state (`docs/disks.md`) |
| `myarc-ddcc1/` | Myarc Disk Controller: WD1770 and WD1772 saves on SSSD to 80-track DSDD, HD warning and failure, head step switches, saved state (`docs/disks.md`) |
| `bwg-fdc/` | BwG Disk Controller: files, formatting, clock, DIP switches, saved state, against MAME (`docs/disks.md`) |
| `evpc/` | TI-99/4A with EVPC: title screen and `CALL EVPC` against MAME, NOVRAM, saved state, conflicts, HSGPL's program (`docs/console-vdp.md`) |
| `sgcpu/` | SGCPU (TI-99/4P): start from an empty HSGPL, and a machine-code probe of its memory map and timing against MAME (`docs/console-vdp.md`) |
| `ti99-8/` | TI-99/8: title screen, Extended BASIC II, keyboard, joysticks, speech, a cartridge, a saved state, and timing against MAME (`docs/ti99_8.md`) |
| `hx5102/` | HX5102 Hexbus drive on a TI-99/8: files against MAME, double density, folders, saved state, other consoles (`docs/hx5102.md`) |
| `ea-debug-single-step/` | E/A DEBUG: XOP 1 breakpoints, LOAD break-in, the single-step debugger board (`docs/interrupts.md`) |
| `heatmap/` | Heat Map window and MCP `heatmap`: recording only while open, layers, spaces, range, reset, click to explorer (`docs/heatmap.md`) |
| `ide/` | Nouspikel IDE card: DSR v18 load and clock probe, files, clock, SRAM kept, settings, menus, explorer tabs, bq4852, Du2k partitions, CHD, saved state (`docs/ide.md`) |
| `scsi/` | WHT SCSI card: files with both DSRs and in block mode, MAME interchange, Disk Explorer, CD Commander and CD Manager, CD audio, conflicts, missing ROM (`docs/scsi.md`) |
| `cf7/` | CF7+ and nanoPEB: volumes as DSK1–DSK3, MOUNT, FORMAT, CFMGR, nanoPEB serial, Disk Explorer, conflicts, saved state (`docs/cf7.md`) |
| `object-files/` | E/A option 3 and 5 programs straight into memory: linking, utilities, start, chains, against TI's loader, menu, Finder, Disk Explorer (`docs/object-files.md`) |
| `assembly-symbols/` | Labels and source lines from xas99 listings and symbol files: two linked modules, stale and renamed files, CPU and Memory Explorers, breakpoints, MCP; TI's console ROM and GROM listings; Parsec's and an xga99 program's, which follow the cartridge; ROM banks (`docs/object-files.md`) |
| `step-over/` | CPU Explorer Step Over: BL return tracking, BLWP/XOP, interrupts, breakpoints (`docs/breakpoints.md`) |
| `pcode-card/` | P-Code card: boot, Filer, Pascal, every controller, saved state, p-Code Explorer, p-System catalogs, CRU conflicts (`docs/pcode-card.md`) |
| `mbx/` | Milton Bradley MBX: TI link, keypad, joysticks, speech, recognition, saved state (`docs/mbx.md`) |
| `v9938-breakpoints/` | V9938 breakpoints (VRAM over 16K, palette, indirect registers, commands), uninitialized VRAM check, heat map over 64K (`docs/breakpoints.md`) |
| `geneve/` | Geneve 9640: boot ROM screens against MAME, instruction timing against MAME, debugging tools, what's disabled, relaunch (`docs/geneve.md`) |
| `mdos-explorer/` | MDOS Explorer on MDOS 6.50, 6.70 and 7.46: tasks, pages, call log, open files, Step Call and Step Over across tasks, breakpoints, edits, reset, saved state (`docs/mdos-explorer.md`) |
| `sid-master-99/` | SID Master 99: SID writes, CRU deselect around disk access, Sound Explorer SID tab, MCP, breakpoint, saved state, Settings (`docs/sid-master-99.md`) |
| `cpu-speed/` | Emulator > Speed, Pause When Inactive, Reset with Scrambled RAM (`docs/settings.md`) |
| `cycle-counter/` | CPU Explorer's Count Cycles and the `cycles` tool (`docs/ui.md`) |
| `step-back/` | Step Back, the undo log and the `step_back` tool (`docs/ui.md`) |
| `pgram-hsgpl/` | The PGRAM and HSGPL cards, against MAME (`docs/memory-cards.md`) |
| `ir-handsets/` | The TI-99/4's IR handsets (`docs/input.md`) |
| `debug-opcodes/` | Classic99 debug opcodes, and more than 4 sprites on a line (`docs/settings.md`, `docs/console-vdp.md`) |
| `superams-32mb/` | SuperAMS at 16 and 32 MB (`docs/settings.md`) |
| `clip-clock/` | `CLIP` and `CLOCK` devices (`docs/settings.md`) |
| `speak-screen/` | Speak Screen and Speak Screen Changes (`docs/ui.md`) |
| `favorites/` | Favorites menu, window and `.tifavorite` files (`docs/favorites.md`) |
| `library/` | Library window: scan, search, sets, opening with hardware, previous setup, pictures, adding files and zips, duplicates, moving, manuals' text (`docs/library.md`) |
| `zipped-tapes/` | Tapes in `.zip` files: good and bad zips, read-only, `OLD CS1`, relaunch (`docs/cassette.md`) |

The built-in TIPI's scripts stay in `tools/` (`test-tipi-web.sh`, `test-tipi-xb.sh`; see `docs/tipi.md`).
