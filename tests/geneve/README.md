# Geneve 9640

Test build with `-MCPServer YES -AutomationMenu YES`, `geneve.zip` in the ROMs folder. MAME is `mame geneve -rompath <roms>`.

## Boot

1. Settings > Emulator > Console: Geneve 9640. The window's title follows, and a **Boot ROM** picker appears.
2. With each boot ROM, `reset`, and take a `screenshot` after 3 and after 10 seconds. The same as MAME's `-bios 0.98`, `1.00`, `2.00`:
   - 0.98 and 2.00: a swan. 1.00: "Geneve 9640, Boot Bios v1.00".
   - then "CAN NOT READ FROM FLOPPY DISK / PRESS ANY KEY TO RETRY" on light blue (black text on 1.00).
3. `state`: PC about >09A0 (2.00: >0C64), WP >F000, native mode, map >F0 >00 >BA >36 >ED >EE >03 >EF.
4. The same with the HFDC chosen and the IDE card turned on before switching to the Geneve.
5. Quit and relaunch: it's still a Geneve and boots.

## Keyboard

With the HFDC chosen and no disk. The menus compare with MAME's `-peb:slot8 hfdc`.

1. ROM 0.98: at "PRESS ANY KEY TO RETRY", `type` a space. The swan comes back once, then the same prompt, and it stays there.
2. ROM 1.00: `reset`, then `type` `{HOLD SPACE}` with `wait` false. "Geneve Boot Menu" appears, with 1 to 5.
3. `type` `{RELEASE SPACE}5`: "CAN NOT READ FROM FLOPPY DISK". Again from step 2 with 1: "SYSTEM/SYS NOT FOUND ON RAMDISK". Any key retries.
4. Settings > Keyboard shows the 101-key keyboard. Give A another Mac key, and it alone presses A; Restore Defaults undoes it, and the TI-99/4A's map is unchanged.
5. Click the emulator window and press keys on the Mac's own keyboard: the prompt retries.
6. Settings > Keyboard > Geneve Caps Lock: with Opposite, letters typed at the MDOS prompt are upper case while the Mac's Caps Lock is off, and the picture's key says "not ⇪". Same as Caps Lock: lower case again. With Opposite, quit and open TiMac again: at the first prompt `type` `DIR DSK2.` arrives in capitals, and so does a key pressed on the Mac. The same with every boot ROM and on the GenMod.

## MDOS

Use copies of the disks. DSK1 holds MDOS 6.50 (`GeneveOpSys650-redistributionpermitted2020.dsk`), boot ROM 0.98, HFDC.

1. `reset`. After about 42 seconds: "GENEVE OS Version 6.50" and `A:\>`. The Heat Map, Memory and CPU Explorers can be open.
2. `type` `DIR{ENTER}`, `MODE 40{ENTER}`, `MODE 80{ENTER}`; `read_screen` shows each.
3. `COPY CON NOTE{ENTER}First{ENTER}Second{ENTER}{CTRL+Z}`, then quit, relaunch, and `TYPE NOTE`: both lines. MAME (`-flop1`) lists the file too.
4. With a second disk in DSK2: `COPY A:NOTE B:HI`, then `FORMAT B: /18`: "0 bad sectors", and `DIR B:` is empty.
5. The same with MDOS 6.70 on a 720K disk.
6. MDOS 6.50 with boot ROM 1.00.
7. MDOS 7.46 with boot ROM 2.00, on the HFDC and the CorComp Rev A. From a copy of its distribution (TIFILES): `xdm99.py mdos746.dsk -X DSDD -n MDOS746 -t -a MDOS/SYSTEM-SYS EPROM/LOAD-MFM`.

## Hard disk and cards

Use copies of the images. Boot ROM 2.00 unless it says otherwise.

1. `geneve.chd` in WDS1, boot ROM 1.00, no floppy: MDOS 6.50 boots to its login.
2. MDOS 7.46 on a floppy (boot it first, so the disk's AUTOEXEC doesn't run): `MD E:\TEST`, `COPY A:TI1 E:\TEST\TI1`, `TYPE E:\TEST\TI1`.
3. MDOS 7.46 on each controller: DSDD on the CorComps and the Myarc, DSSD on the TI. `COPY CON HI`, `TYPE HI`.
4. Horizon at >1400 (512Kx8, 4 chips), TIPI at >1800, IDE at >1900, both RS232 cards: `GENCFG -disp` lists them all, and the Speech Synthesizer.
5. `GENCFG`, then F, 4, 2, `{F6}`: formats the Horizon. The commands under **Cards** in `docs/geneve.md` copy a file to it, the IDE drive and the TIPI, and `TYPE` shows it. With `SYSTEM-SYS` on the RAM disk and B, 4 in `GENCFG`, `reset` with no disks boots from it.
6. TIPI with `LOAD-TIP` and `SYSTEM-SYS`, no controller, Horizon or IDE: 10 resets in a row each boot in about 19 seconds.
7. GPL mode, Extended BASIC: `OPEN` and `PRINT` to `RS232.BA=9600`, `RS232/2.BA=1200`, `RS232/3.BA=300`, `RS232/4.BA=9600`, `PIO` and `PIO/2`: `serial` `log` shows each text on its own port.
8. IDE at >1900 with `LOAD-IDE` (its header corrected: **IDE** in `docs/geneve.md`) and `SYSTEM-SYS` on IDE1, no controller or TIPI, boot ROM 2.00: `A:\>` in about 15 seconds. Then `SCSMAP 1A`, `ASSIGN G=SCS1:` and `DIR G:`.
9. The same with the SID Master 99 on: the boot is silent, and `sound` `log` holds only the four mute commands at PC >0290. (The IDE DSR's buffer is at >5800, where the SID listens until a card is selected.)
10. SCSI at >1200, DSR 1.5, boot ROM 2.00, MDOS 7.46 from floppy: `ASSIGN G=SCS1:`, `COPY A:SYSTEM-SYS G:SYSOFF` (about 40 seconds, most of it the floppy), `PDMA ON`, `COPY G:SYSOFF G:SYSON`. Expected: `PDMA` says OFF at first; both files match the original; with PDMA on, the CRU log has >1206, >1208 and >120C.
11. Copy `LOAD-SCS` (its header corrected: **SCSI** in `docs/geneve.md`) and `SYSTEM-SYS` to SCS1, eject the floppies, `reset`. Expected: "LOAD-SCS v2.7", then `A:\>`. The same with DSR 1.6b (`PDMA` says ON) and on the GenMod.
12. SCSI at >1400: MDOS from floppy still reads `G:`. At >1000: `LOAD-MFM` fails, as the SCSI card comes before the HFDC.

## Mouse

1. A disk with `BUSMOUSE`, `BUSMOUSF` and `MDTEST` (MDOS746DIS `MOUSE\BUS` and `MOUSE\PGMS`) and MDOS. Turn on Settings > Joysticks > Geneve Mouse.
2. `BUSMOUSE`, `MDTEST`, then `1` (set mouse) and `3` (show it): X >00B0, Y >0018.
3. `mouse` with `dx` 60, `dy` 20: X >00CE, Y >0022. `buttons` Left, Middle, Right: BUT1, BUT2, BUT3 >FF00 while held, and the click's place below.
4. Click the emulator screen: the subtitle says the mouse is captured. Escape releases it.

## Saved states

1. In `MDTEST`, and in the middle of Parsec in GPL mode: pause, `save_state`, `step` 1000 and note the registers. `load_state` and `step` 1000: the same registers (only `state`'s scans per second differs).
2. Quit, launch, `load_state` the Parsec one: the same picture, and the game goes on.
3. Switch to the TI-99/4A, then load it again: the Geneve is back.

## PFM 512

Make a disk with MDOS 7.46, `LOAD-MFM` and the files of the distribution's `PFM` folder. Settings > Emulator > Boot ROM: PFM 512.

1. **Erase PFM…**, then boot from the disk as with ROM 2.00. `PFMPROD` prints `1F5B 0200 0400 Atmel 29c040 PFM512` (`1FA4 0100 0800 Atmel 29c040a` on a PFM 512A).
2. `PFMCOREUP COREV802`, `Y`, Escape; `PFMSYS SYSTEM-SYS`, `Y`. `PFMCRC` says "Geneve OS integrity confirmed".
3. Eject the disks and `reset`: "GENEVE 9640 PFM BOOT BIOS Version 8.02", then MDOS starts in a few seconds. The same after TiMac is quit and opened again.
4. `reset`, then `type` `{HOLD SPACE}` with `wait` false: "Select PFM PLUS Option", which `read_screen` shows too.
5. With a 360K disk in DSK2, `PFM512F DSK2.`, `Y`, `REMAP 6T`, `ASSIGN F=DSK6:`: `DIR F:` lists it, and a program on it runs (`F:PFMCRC` with the PFM tools' disk). The same on the PFM 512A.

## GenMod

Console: Geneve 9640 GenMod, with `genmod.zip` in the ROMs folder. Boot ROM 2.00, MDOS 7.46.

1. It boots with TI mode on and off. `MEM` says 237 pages with it on, 236 off (229 in MAME, whose MEMEX switch 2 is off); the stock Geneve has 72. Boot ROM 1.00 says "GenMod version" and boots MDOS 6.50.
2. TI mode off: `&TI1` says "not configured for GPL (TIMODE/TIMODE2) emulation!". On: Parsec runs and speaks.
3. Turbo off and on while MDOS runs.
4. Timing, as below but with boot ROM 1.00 and TI mode off; in MAME `genmod`, and `:peb:slot2:memex:ram2meg` for `:dram` in `timing.lua`. The same 693 of 918 agree.
5. `poke` and `peek` `physical` at >172000 (page >B9), >178000 (>BC) and >1A0000 (>D0) agree; >0F4000 (>7A) and >174000 (>BA) stay 0.
6. The PFM steps above.
7. Built-in TIPI at >1800 with `LOAD-TIP` and `SYSTEM-SYS` unmodified in `tipi_disk`, no controller: `A:\>` in about 20 seconds with TI mode on and off, and again after a reset. `ASSIGN I=TIP1:`, `DIR I:` lists the files. Boot ROM 1.00 doesn't find them. Last run: 2026-12-25, passed.

## Debuggers

1. In GPL mode at the cartridge menu, GPL Explorer, Step: >02F7 `RAND >FF`, >02F9 `SCAN`, >02FA `BR >02F7`, round and round. In TI BASIC, a GPL PC breakpoint at >2C75 stops on a CALL as a line is entered; Step Over goes to >2C78.
2. Extended BASIC in GPL mode: a breakpoint on GPL PC >6AB1 stops at its prompt, one on GROM read >6000->7FFF names the byte, and one on BASIC line 20 stops there.
3. `heatmap` `record` in Parsec: spaces CPU, VRAM, GROM and Geneve RAM; >833E in CPU is >1DC33E in Geneve RAM (block 4 is page >EE).
4. All of the "Break on" checks, at the MDOS prompt and during `DIR`: no hit. All but five are disabled in the window.
5. CRU Explorer: the TMS9995 flags at >1EE0. The CPU Explorer shows the decrementer and interrupts.

## GPL mode

`make-gpl-disk.sh` makes the disk: MDOS 7.46, GPL and Parsec. Boot ROM 2.00, the HFDC.

1. `&TI1{ENTER}`: "Which cartridge do you want to load?". `A:PARSEC{ENTER}`, then ENTER, a space and `2`: Parsec's title, as on a TI.
2. A space, then `joystick` Fire starts it, and Up and Down steer.
3. The same with `XB24` to `XB246` from `library/disks/COLLECT/Geneve/genevecarts/XB.dsk`. `type` a three-line program: no key is lost. `CALL JOYST` prints the arrow keys and a held `joystick`; I, J, K and M still type at the prompt. `CALL SAY("HELLO")` speaks.
4. `&TI2{ENTER}`: the 80-column menu.
5. With a cartridge loaded, F1 and F2 on GPL's screen switch between "protect" and "unprotect" for >6000 and >7000, and `state`'s "writable" follows.
6. `EA`, and `MOON-MINE` and `TE2` to `TE24` from `genevecarts`, run too. In TE2 (option 2, `1`, default settings) with RS232/1 connected, MCP's `serial` `send` shows on the screen and typed text goes out, at 300 baud with even parity; 800 characters in a row lose nothing. A `LOGON` file on DSK1 is sent at the start. With a second copy of the app as a TI (`open -n`, `-MCPPort 9951 -ConsoleModel ti99_4a`) and RS232/1 joined over TCP, CTRL-4 sends a text file one way and a binary one the other, and both arrive identical. The second copy starts with the first one's disks: eject them. If a file of a set is missing, GPL goes back to its question.

## Timing

Disk Controller None, boot ROM 0.98.

```
xas99.py -R -5 -b timing.a99 -o /tmp/timing.bin
timing.py run /tmp/timing.bin > /tmp/ours.txt
TIMING_BIN=/tmp/timing.bin mame geneve -rompath <roms> -video none -sound none -nothrottle -seconds_to_run 60 -autoboot_script timing.lua > /tmp/mame.txt
timing.py /tmp/ours.txt /tmp/mame.txt
```

- The run takes about 2.8 seconds of real time (it's 2.3 seconds of timed loops, and the setup).
- 693 of 918 within 1%. The rest are only DIV, DIVS, MPYS, SLA R0, LDCR and STCR (27 each), and MOVB VDP with registers on the chip (9): see **Timing** in `docs/geneve.md`.

## Tools

1. `pause`, `step`, `step` with `count` 5; the CPU Explorer shows the registers at >F000.
2. A PC breakpoint at the PC that `state` shows while boot ROM 0.98 waits for a disk, then `reset`: stops there. A RAM write breakpoint at >F100–>F108, then `reset`: stops after `MOVB R0,*R15`.
3. `poke` and `peek` `space` `physical` at >020000 agree; >200000 is refused. So do `cpu` at >F020 (on the chip).
4. Memory Explorer: the page of each block, and links to the pages.
5. At the MDOS prompt, `pause`, and `peek` `physical` at the last map register's page × >2000 + >1000: the bytes behind >F000 are trashed, most of them only at even addresses. MDOS, `COPY` and Parsec in GPL mode work all the same. Last run: 2026-12-26, passed.

## Disabled

- Menus: all of Cartridges and Tapes, Load E/A Program….
- `open` of a cartridge and `load_object`: "The Geneve 9640 is running…".
- Settings: Cartridges, Memory (but not the Horizon), Grommy2, Thermal Printer, P-Code card, single-step board and CF7+.
- Settings > Joysticks: MBX can't be chosen; the Mechatronics Mouse can (`tests/mechatronics-mouse/`). With MBX chosen on a TI, the Geneve shows Joysticks and the MBX is unplugged, also after a restart; back on the TI, it's plugged in again.

## Back to a TI

1. Paused on the Geneve, `load_state` a TI-99/4A state: it runs, as a 4A.
2. TI-99/4A, `extended_basic.rpk`: a FOR loop to 1000 prints SUM 500500. `parsec.rpk` starts, and >8379 grows 60 a second.
