> This page describes **TiMac 2.0**, which is in beta. For the regular release, see the [1.x README](https://github.com/webdeck/TiMac/blob/v1/README.md).

# Introduction

**TiMac** is a TI-99/4A home computer emulator for macOS, written in Swift and SwiftUI. It requires macOS 14.6 or later and runs on Macs with Apple Silicon or Intel processors.

# Installation

Download the .dmg disk image from the [GitHub Releases page](https://github.com/webdeck/TiMac/releases) to your Mac.  Open the disk image and drag the **TiMac** application to your **Applications** folder, and then you can eject the disk image and put the .dmg disk image file into the trash.

Double-click the **TiMac** application icon to launch it.

After that, TiMac tells you when there's a new version and can install it for you (see **Updates**).

On first launch, you will need to select a folder that contains all the ROM images for the console and peripheral devices.  You only need one file in that folder, the `ti99_complete.zip` file that contains all of the TI MAME ROM images.  You do not need to unzip this file.  You can change the folder later in the **ROMs** tab of the **Settings** window, which also shows which ROM sets were found.  **This file is not included with the TiMac emulator and must be provided by you.**  You must legally possess the physical device ROMs in order to use the ROM images with this emulator.

# Features

## Consoles

TiMac can emulate the original TI-99/4, the popular TI-99/4A, and the updated TI-99/4QI (Quality Improved, which removed support for ROM-only cartridges).  **TI-99/4A with EVPC** is a TI-99/4A with SNUG's Enhanced Video Processor Card: a V9938 with 80 columns, set up with switches in the same tab or with `CALL EVPC` from TI BASIC (which needs memory expansion, and is in German).  **SGCPU (TI-99/4P)** is SNUG's TI-99/4A on an expansion card, with the EVPC, 1 MB of mapped memory and a faster 16-bit bus.  It has no cartridge port; its GROMs come from the HSGPL card, whose flash TiMac sets up the first time.  **TI-99/8** is the successor TI never released, with 64K of memory, TI Extended BASIC II, a 54-key keyboard and speech built in.  Its BASIC doesn't work with a TI-99/4A disk controller fitted, so choose the HX5102 Hexbus Drive, or None, in Settings > Disks to use it.  You can select the console to emulate in the **Emulator** tab of the **Settings** window.

It also emulates the Geneve 9640, Myarc's computer on a card for the Peripheral Expansion Box, with a TMS9995 CPU, 512K of RAM and a V9938, and the GenMod, which gives it a MEMEX card's 2 MB.  It starts MDOS from a floppy disk in **DSK1** (it takes about 40 seconds) or a hard disk in **WDS1**; MDOS 6.70 and earlier need boot ROM 0.98 or 1.00, MDOS 7.30 and later need 2.00.  It works with all the disk controllers, and with the RS232/PIO cards, the TIPI (at CRU >1800), the Horizon RAMdisk (>1400), the IDE card (>1900), the SCSI card (>1200), the Speech Synthesizer, the SID Master 99 and the FORTi.  With a PFM 512 in place of the boot ROM, MDOS starts from flash memory in a few seconds, without a disk.  It runs MDOS's commands, and runs TI-99/4A cartridges from disk with MDOS's `GPL` program.  It needs `geneve.zip` in the ROMs folder (`genmod.zip` for the GenMod), and has no use for cartridges, tapes, TI memory expansion cards, CompactFlash adapters and the other devices that need a TI-99 console, so their menus and settings are disabled.

## Video Display Processors (VDP)

TiMac can emulate the TMS9918A video chip used in the TI-99/4A and TI-99/4QI, as well as the TMS9918 used in the TI-99/4.

It also can emulate modern replacements for the TMS9918A, including the F18A, the PICO9918, and the PICO9918 PRO, thanks to the `pico9918-core` library.  It also offers the V9938, with its 80-column text, 256-color bitmap modes, and 128K of video RAM, for software written for TI-99/4A 80-column cards that use it.

You can select the Video Display Processor to use on the **Video** tab of the **Settings** window.  You can also choose between 60Hz (NTSC) or 50Hz (PAL).

The **View** menu sets the size of the emulator screen: **Screen Size 1×** (`⌥⌘1`), **2×** (`⌥⌘2`) or **4×** (`⌥⌘4`), and **Enter Full Screen** (`⌃⌘F`).

**View > Display Filter** changes how the TI's pixels are drawn:
- **Sharp**: plain square pixels (the default).
- **TV (Composite)**: a TV on the TI's composite video output, with the color fringes it gave fine detail.  80-column text is hard to read, as it was then.
- **TV (Soft)**: the same soft color without the fringes.
- **Scale4x**: rounds stair-steps without adding colors.
- **hq4x** and **2xSaI**: round stair-steps and blend them.

**View > Scanlines** adds dark gaps between the TI's lines, with any filter.  **Settings > Video** has the same choices, how dark the gaps are, and whether screenshots and movies include the filter and scanlines.  At Screen Size 1× on a display that isn't Retina there's no room for scanlines, so none are drawn.

## Console Functionality

TiMac emulates the TMS9900 CPU, the Video Display Processor, the TMS9919 sound chip, the TMS9901 CRU chip, the console memory map (including ROM, Scratchpad RAM, GROM, and VDP memory), keyboard, joysticks (via both gamepads and keyboard), the cassette interface (using WAV files), and the cartridge port.

## Cartridges

[MAME RPK cartridge images](https://www.ninermame.org/setup/newrpkcarts) can be inserted by selecting **Open Cartridge...** (`⌘O`) from the **Cartridges** menu.  **Cartridge images are not included with TiMac and must be provided by you.**  You must legally possess a copy of any cartridges used with this emulator.

### Raw .bin Images

**Open Cartridge...** also opens `.bin` cartridge images, such as those made for the FinalGROM 99.  You can also choose **Open With > TiMac** in the Finder, or drop one on TiMac's Dock icon.  To open them with a double-click, select a `.bin` in the Finder, choose **File > Get Info**, pick TiMac under **Open with** and click **Change All...**; macOS otherwise uses Archive Utility.

- **Sets of files:** the last letter of the name says what a file holds: `G` is GROM, `C` is ROM and `D` is the second ROM bank.  Open any one of them and TiMac loads the whole set.  The first time, it asks to read the folder, because macOS only gives it the file you picked.
- **Bank order:** TiMac works it out from the image's headers.  When they don't settle it, a name ending in `-9`, `_9`, `-3` or `_3` means inverted banks.
- **Cartridge RAM:** images that ask for the FinalGROM 99's RAM or GRAM modes get it, and its contents are saved between launches.
- **Other files:** if a `.bin` has no TI cartridge header, TiMac says so and lets you insert it anyway.

Cartridges that need other hardware, such as MBX or SuperSpace, still need an `.rpk`.

### MAME RPK Format

TiMac supports all RPK formats supported by MAME for cartridges:

| Board Type | Description |
| --- | --- |
| `standard` | 8KB ROM, no banking |
| `paged` | 2 x 8KB ROM banks, like Extended BASIC |
| `paged378` | Up to 512KB ROM, banked by writing to ROM addresses |
| `paged377` | Up to 2MB ROM, banked by writing to ROM addresses |
| `paged379i` | Up to 128KB ROM, inverted banks |
| `gromemu` | GROM emulation from >6000 to >FFFF, with ROM paged like `paged378` |
| `paged12k` | Paged 12KB - 4KB fixed with two 4KB paged banks |
| `minimem` | Mini Memory - 4KB ROM with 4KB battery-backed RAM |
| `super` | Super Space - RAM banks switched by CRU bits |
| `mbx` | MBX - ROM with 1KB RAM |
| `paged7` | TI-Calc style banks at >7000 |
| `pagedcru` | Banks switched by CRU bits |

TiMac also supports these extended .rpk formats:

| Board Type | Description |
| --- | --- |
| `finalgrom99` | FinalGROM99 emulation (see below), where the SD card files live in a designated folder |
| `ubergrom` | UberGROM - GROM simulator: 120KB flash, 15KB GRAM, EEPROM config |
| `gigacart-rom` | Gigacart - 8KB banks by write address and data, up to 8GB |
| `gigacart-grom` | Gigacart with GROMs - 8KB banks by write address and data |
| `gigacart-cpld` | Gigacart with CPLD - 8KB banks by write address and data, boot GROM in the last 256 bytes |

TiMac also includes a Quick Look extension for the Finder.  If you select a cartridge image in the Finder and press the space bar, it will show the details of the cartridge board and its contents.

### Miniwriter III+

DataBioTics' Miniwriter III+ is a word processor cartridge with a parallel printer port of its own, so it prints without an RS232/PIO card.  Open its 8K ROM image (`.bin` or `.rpk`), then connect **Miniwriter PIO** in **Window** > **Serial Explorer**, for example to the emulated printer (see **RS232/PIO Cards** for the choices).  Press `CTRL 3` to print the text through the port.

The Miniwriter II has the same software without the port, and TiMac can't tell their images apart.  With nothing connected to **Miniwriter PIO**, the title says MINIWRITER II and `CTRL 3` does nothing; connect the port before starting the cartridge to see MINIWRITER III.  The port only sends.

### FinalGROM99

Alternatively, TiMac includes support to emulate the popular **FinalGROM99** cartridge.

In order to use the FinalGROM99, you must provide a folder on your computer that contains the cartridge images in the [FinalGROM99 format and naming convention](https://endlos99.github.io/finalgrom99/) - this is effectively the SD card used with the FinalGROM99.  Select this folder on the **FinalGROM99** tab of the **Settings** window.  **The FinalGROM99's SD card cartridge image files are not included with TiMac and must be provided by you.**  You must legally possess a copy of the cartridges in order to use them with this emulator.

The FinalGROM99 can be inserted by selecting **Insert FinalGROM99** (`⇧⌘O`) from the **Cartridges** menu.  When the FinalGROM99 is first inserted, after exiting the title screen, it will display a menu of all of the cartridge images found in its folder.  Once a cartridge is chosen, it will remain in place if the emulator is reset.  Choose **Reset FinalGROM99** (`⇧⌘R`) from the **Cartridges** menu to reset the console to the title screen and then press any key and select the option for **FINALGROM 99** to return to the FinalGROM99 selection menu.

The Quick Look extension also previews FinalGROM99 `.bin` cartridge images.  Select one in the Finder and press the space bar to see the programs named in its header.  For a cartridge made of several files (`C`, `D` and `G`, such as Extended BASIC), selecting any of them shows all the files in the set, what each one holds, and the headers from all of them.  It also lists a needed file that is missing.  This works for files inside your home folder; elsewhere, only the selected file is shown.

### StrangeCart

The [StrangeCart](https://github.com/Speccery/StrangeCart-Doc) by Erik Piehl is a cartridge with an ARM microcontroller that serves many cartridge images from its flash.  TiMac emulates its documented behavior: it does not run the ARM firmware, so StrangeBASIC (`CALL BASIC`, `CALL RUN`, `CALL LIST`) and the ARM demos don't run.

Put the StrangeCart firmware (`firmware-2024-12-31.bin` from the StrangeCart-Doc repository) in your ROMs folder: its built-in images, starting with the StrangeCart's Mini Memory, come from it.  The **ROMs** tab of **Settings** shows whether it was found, with its version; it also shows the SHA1 of every ROM found, and an error for a file whose SHA1 isn't an accepted one.  Then choose **Cartridges > Insert StrangeCart** for the firmware's images alone, or **Cartridges > Insert StrangeCart with Flash Image…** and pick a flash image (an SC21 file made with the StrangeCart's `flash_creator`), whose images follow the firmware's; **Insert Recent StrangeCart** lists the flash images you've used.  In the **StrangeCart** tab of **Settings** you can pick the running image (this resets the console), change or clear the flash image, and choose the folder that plays the **SCD1** drive (also **Cartridges > Choose StrangeCart SCD1 Folder…**).

From TI BASIC with image 0: `CALL CARTS` lists the images and `CALL CARTS(n)` switches to one; `SAVE SCD1.NAME`, `OLD SCD1.NAME`, `DELETE "SCD1.NAME"` and `CALL SCDIR` use the SCD1 folder; `CALL GRAM(256)` copies the system GROMs to GRAM (add 1, 2, 4 to make GROM 0, 1, 2 writable).  Banked ROM, GROM, Mini Memory and system GROM images work.  The selected image is kept across launches and in saved states, and each image with RAM (the Mini Memory images and those with RAM at `>6000`) keeps its RAM across image changes and launches.

## Keyboard

When the main emulator window (**Window** > **TI-99/4A**, `⌘E`) has focus, your Mac's keyboard will send equivalent key presses on the TI keyboard.  The Mac's `Option` key acts as the TI `FCTN` key.  The Mac's arrow keys act as the TI `FCTN` arrow keys.  Similarly, punctuation symbols on the keyboard will map to their TI `FCTN` or `SHIFT` equivalents automatically.  The Mac `Caps Lock` key will map to the TI `ALPHA LOCK` key.

To change any of this, open the **Keyboard** tab of the **Settings** window:
- **ALPHA LOCK**: **Same as Caps Lock** (the default) or **Opposite of Caps Lock**, so that `ALPHA LOCK` is down while `Caps Lock` is off.
- The picture is the keyboard of the console you're emulating.  **Show** switches it between what the keys type **Alone** and with `SHIFT`, `FCTN` or `CTRL`, with the Mac keys that type it.  Click a TI key to give it one or two Mac keys: click a box, then press the Mac key, with or without `Shift`, `Control` and `Option`.  For example, `F9` can be `FCTN-9` (BACK), or `⌥5` can be `[`.  The **x** beside a box clears it.
- A Mac key presses only one TI key, so choosing it again moves it, and a message says where it was.
- Combinations in gray work by themselves: with `Option` as `FCTN`, `⌥2` is `FCTN-2` (INS).
- **Paper Feed**: the Mac keys that work the Thermal Printer's paper-feed button (`End` by default) while the printer is on.
- **Restore Defaults** puts back the original keys for the keyboard shown.  The TI-99/4, which has no `FCTN`, `CTRL` or `ALPHA LOCK`, keeps its own set of keys.
- On a Geneve 9640 the picture is its 101-key PC keyboard, with its own set of keys: `F1`–`F12`, the arrows and the keypad are themselves, `Option` is `Alt`, the keypad's `Clear` is `Num Lock`, `F13`–`F15` are `PrtSc`, `ScrLk` and `Pause`, and `Help` is `Ins`.  `Caps Lock` follows the Mac's, or its opposite, as `ALPHA LOCK` does.

Keys that work the joysticks are set in the **Joysticks** tab, and can be TI keys too.  Pasting always uses the original keys, whatever you choose here.  `ALPHA LOCK` makes pasted lower case into upper case, as it does typed text.

The **Edit** menu has a **Paste to TI Keyboard** menu item (`⌥⇧⌘V`, or `⌘V` when the emulator window has focus) that allows you to paste text into the emulator as if you typed the keys.  While pasting, it becomes **Stop Pasting** (`⌘.`).  The emulator will run at maximum speed while pasting, as fast as your computer will let it.  (You can change the speed at any time with **Emulator > Speed**, but typically you should leave it at Normal, the same speed as the hardware TiMac is emulating.)

## Joysticks and Mouse

TiMac emulates both TI joysticks.  The first two game controllers connected to your Mac are joysticks 1 and 2: the d-pad or left thumbstick moves, and any face button, shoulder button or trigger fires.

You can also use the Mac keyboard.  These are the default keys, as on the TI's split keyboard:

| | Up | Left | Right | Down | Fire |
| --- | --- | --- | --- | --- | --- |
| Joystick 1 | `E` or `↑` | `S` or `←` | `D` or `→` | `X` or `↓` | `Q` |
| Joystick 2 | `I` | `J` | `K` | `M` | `Y` |

While a program reads a joystick, its keys act only as that joystick; otherwise they type as normal.

To change the keys and buttons, open the **Joysticks** tab of the **Settings** window:
- **Joystick Keys**: each direction and fire can have two Mac keys, including the numeric keypad, function keys, `Shift`, `Control` and `Option`.  Click a direction or **Fire** on the joystick, click one of its two keys, then press the new one.  `Delete` or the x button clears it, and `Escape` cancels (so neither can be a joystick key).  A key works only one direction or fire button, so choosing it again moves it.
- **Game Controllers**: click a button on the drawing to choose what it does.  Each face button, shoulder button and trigger can fire, move the joystick, press a key (for example `P` to pause, or `1` to pick from a menu) or do nothing.  The choices apply to both controllers.  The d-pad and left thumbstick always move the joystick.  While the MBX is on the joystick port, the tab shows separate choices for it: the trigger, buttons 1–3, a key or nothing.
- **Restore Defaults** puts back the original keys, and the buttons shown.

On a real TI-99/4A, `ALPHA LOCK` down blocks joystick up.  Turn on **Alpha Lock Blocks Joystick Up** in the **Joysticks** tab of the **Settings** window to emulate this.

On the TI-99/4, **Joystick Port** also offers **IR Handsets**, the infrared keypads and joysticks TI canceled before the console shipped, which its ROM still supports.  The Mac's letter and number keys then type on handsets 1 and 2, and joysticks 1 and 2 steer theirs with 15 positions an axis; `CALL JOYST` returns -7 to 7.

To use the [Mechatronics Mouse](https://www.ninermame.org/using/mouse/mecmouse) instead of the joysticks, set **Joystick Port** to **Mechatronics Mouse** in the **Joysticks** tab of the **Settings** window.  Click the emulator screen to capture the Mac's pointer for the mouse.  Press `Escape`, or switch to another window or app, to release it.  On a Geneve 9640 it works with TI software in GPL mode.

On a Geneve 9640, turn on **Geneve Mouse** in the same tab.  It is captured the same way, has three buttons, and works beside the joysticks.  MDOS needs its driver first (`BUSMOUSE`, in the `MOUSE\BUS` folder of the MDOS 7.46 distribution).

## Disks

The **Disks** tab in the **Settings** window will let you choose the disk controller to emulate.

You can insert or eject a floppy or hard disk image using the **Disks** menu or the disk icons in the emulator window's title bar (see **Menus**).  The emulator supports both sector and track dump format `DSK` images for floppy disks, `HFE` format for raw FM/MFM encoded floppy disk images, and the `CHD` format for hard disk images.  **Disk images are not included with TiMac and must be provided by you.**

You can create new blank floppy or hard disk images using the **Disks** menu.

You can also use a Mac folder as a disk (`FIAD`, Files In A Directory).  Choose **Insert Folder…** in the **Disks** menu, or drag the folder onto the emulator window, which puts it in the first free drive.  The TI sees its files as a floppy, or as a hard disk with the Myarc HFDC:

- What the TI saves, renames and deletes changes in the folder, and deleted files go to the Trash.  What you change on the Mac appears on the TI, within a few seconds, once no TI program has a file open.  If both change the same file, the Mac's version is kept as `name (Mac copy)`.
- `TIFILES` and V9T9 files keep their type.  BASIC source (`.bas`, `.xb` or `.b99`, with line numbers) loads with `OLD` and is saved back as text.  Other text files are DIS/VAR 80, and anything else is DIS/FIX 128.  Files the TI creates are saved as `TIFILES`.
- A period in a name becomes a slash, as on the TIPI: `hello.bas` is `DSK1.hello/bas`.
- Subfolders work on a hard disk, and on a floppy with the HFDC (up to three).
- A folder that's too big for a floppy is refused.  A folder can't be formatted: the TI gets an error, and nothing changes.

TiMac also includes a Quick Look extension for the Finder.  If you select a disk image in the Finder and press the space bar, it will show a catalog of that disk image.

Double-clicking a disk image in the Finder will automatically launch TiMac and attempt to insert the disk into an available drive.  If there is no available drive slot, TiMac will ask what to do.

## Cassette Tapes

You can insert or eject a cassette tape `WAV` file using the **Tapes** menu or the cassette icons in the emulator window's title bar (see **Menus**).  You can also play, stop, record, rewind and fast forward with either one, and scrub through the tape with the cassette icons' slider.  The `WAV` file can also be in a `ZIP` file (one `WAV` file in each); a zipped tape is read-only, so it only goes in **CS1**; unzip it to record on it.  **Cassette tape WAV files are not included with TiMac and must be provided by you.**  You can create and insert a new blank tape using the **Tapes** menu.

## TIPI

The **TIPI** tab in the **Settings** window allows you to enable TIPI emulation, either [running locally](https://github.com/jedimatt42/tipi/blob/main/emulation/local/README.md) or connecting to a Raspberry Pi TIPI running in [Emulation Mode](https://github.com/jedimatt42/tipi/wiki/emulation-installation).  While it's on, a TIPI icon in the emulator window's title bar shows its traffic and connection (see **Menus**).

When running locally, you must select the folder where the TIPI's files will reside.  This can be an empty folder, and TiMac will create the storage area for the TIPI inside.  You then can [place your TIFILES files or DSK images](https://github.com/jedimatt42/tipi/wiki/Disk-Images) into the `tipi_disk` subfolder inside of the folder location you selected.  **The contents of the tipi_disk folder are not included with TiMac and must be provided by you.**

To use the TIPI mouse, turn on **Send the Mac Mouse to the TIPI** in the **TIPI** tab of the **Settings** window.  Click the emulator screen to capture the Mac's pointer; press `Escape` to release it.  TIPI passes the motion and the left, right and middle buttons to programs that read its mouse (TIPI message `>20`).  It works alongside the joysticks, and alongside the Mechatronics Mouse, which then both get the same motion.

On the TI-99/8, turn the TIPI off to use the built-in Extended BASIC II, which otherwise stops at a blank screen.  Cartridges can use the TIPI there.

By default, the TIPI runs at CRU address `>1000` so that it is checked before any floppy or hard drives.  However, if you want to only use the TIPI and not use a hard or floppy controller, you can set the CRU address to `>1100` instead in the **TIPI** tab in the **Settings** window.  You can also set the TIPI's CRU address to any other CRU address from `>1000` to `>1F00`. Two cards can't share an address: choosing `>1100` while a disk controller is fitted, or `>1E00` while the SuperAMS is on, shows an error, and so does fitting a disk controller or turning on the SuperAMS while the TIPI is at its address. To put the TIPI at `>1100`, first choose **None** in the **Disks** tab.

### Starting MDOS from the TIPI

The Geneve 9640 and the GenMod can start MDOS from the TIPI, with no floppy or hard disk:

1. In **Settings > Emulator**, choose the console and boot ROM **2.00**.  (The GenMod's boot ROM 1.00 doesn't start from the TIPI.)
2. In the **TIPI** tab, turn on the TIPI and set its CRU address to `>1800`, which MDOS requires.
3. Copy `LOAD-TIP` (in the `EPROM` folder) and `SYSTEM-SYS` (in the `MDOS` folder) from the MDOS 7.46 distribution, which isn't included with TiMac, into `tipi_disk` in the TIPI folder.
4. Choose **Emulator > Reset Console**.  MDOS starts in about 20 seconds.

`A:` is still the first floppy drive.  Type `ASSIGN I=TIP1:`, then `DIR I:`, to use the TIPI's files.

## Peripherals

TiMac supports the following peripherals, configured in the **Settings** window (`⌘,`):
- [Speech Synthesizer](https://www.ninerpedia.org/wiki/Speech)
- [Memory Expansion](https://www.arcadeshopper.com/wp/ti-99-4a-faq-memory-expansion/):
  - TI 32k Expansion RAM
  - SuperAMS Memory Expansion (1MB, 2MB, 4MB, 8MB, 16MB, or 32MB)
  - Myarc Memory Expansion MEXP-1 (128K or 512K, with its RAM disk DSR)
  - CorComp Memory Plus (256K or 512K, with its RAM disk DSR, v3.1 or v2.42)
  - Foundation 128K Memory Card, with any of three DSRs: memory files (`MEM96`), a three-file RAM disk (`DSKX`), or Myarc's RAM disk (`RD`), which also runs Myarc Extended BASIC II
  - Horizon RAMdisk 4000B, with RAMBO and its RAM kept between launches
- Thierry Nouspikel's IDE card, with two hard disks and a clock, for Fred Kaal's IDE DSR (see **IDE Card**)
- Western Horizon Technologies' SCSI host adapter, with hard disks and CD-ROMs (see **SCSI Card**)
- Jaime Malilong's CF7+ and nanoPEB CompactFlash adapters (see **CF7+ and nanoPEB**)
- [Grommy2](https://github.com/Speccery/StrangeCart-Doc/blob/main/grommy2/README.md) system GROM replacement, for [TePhOS 9t9](https://tephos.com) (see **Grommy2 and TePhOS 9t9**)
- Miller's Graphics GRAM Kracker, with a cartridge in its slot (see **GRAM Kracker**)
- TI P-Code card, which runs the UCSD p-System (see **P-Code Card**)
- SID Master 99, a MOS 6581 or 8580 SID sound chip card (see **SID Master 99**)
- FORTi sound card, four more TMS9919 sound chips in stereo (see **FORTi**)
- Up to two TI, CorComp or Myarc RS232/PIO cards, with their serial and parallel ports connected to files, pipes, serial devices, TCP or an emulated Epson FX-80 printer (see **RS232/PIO Cards**)
- The TI Thermal Printer, printing to a Mac printer or PDFs (see **Thermal Printer**)
- `CLIP` and `CLOCK` devices, as in Classic99: the Mac clipboard and the date and time from BASIC (see **Clipboard and Clock Devices**)
- Disk Controllers:
  - [TI Single Density Floppy Disk Controller](https://www.ninerpedia.org/wiki/Floppy_Disk_and_Hard_Disk_Controller_Cards#Single-Density_Floppy_Disk_Controller_Card)
  - CorComp Disk Controller (WD2793) and CorComp Disk Controller Rev A (WD1773), double density, DSK1–DSK4. Rev A's Millers Graphics DSR replaces the top of the TI title screen with its own line; an optional patched DSR doesn't. `tools/make-corcomp-title-rom.py` makes it, `ccfdc_v89mg_title.bin`, from MAME's ROMs (`ti99_ccfdc.zip` or `ti99_complete.zip`), using [jedimatt42's patch](https://jedimatt42.com/4a/ccmgrom/). An older build of the DSR (`cc_mgbank1.bin`, October 11, 1986; MAME's is October 23) works too, as it is or patched the same way (`cc_mgbank1_title.bin`). Both cards can also run CorComp's 1984 DSR, with its own menu and color bars in place of the TI title screen (two 8K `.bin` files, not in MAME), or a version of it that keeps the TI title screen (one 16K `.bin`)
  - Myarc Disk Controller (DDCC-1, WD1770 or WD1772), double density, DSK1–DSK4
  - SNUG BwG Disk Controller (WD1773), double density, DSK1–DSK4, with a clock that dates files
  - HX5102 Hexbus Drive: double density, `DSK1`–`DSK4`. It plugs into the TI-99/8's Hexbus port, where it's the drive that works with Extended BASIC II, or into a TI-99/4 or 4A through TI's Hexbus Interface (CRU >1700), which is fitted with it. The interface needs its DSR, `hexbus-4a-dsr.bin`, in the ROMs folder; `tools/make-hexbus-rom.py` makes it from The Cyc CD's `P1700R0.ROM`
  - [Myarc Hard and Floppy Disk Controller (HFDC)](https://www.ninerpedia.org/wiki/Floppy_Disk_and_Hard_Disk_Controller_Cards#Myarc_Hard_and_Floppy_Disk_Controller)
- [TIPI](https://github.com/jedimatt42/tipi/wiki):
  - Running [locally on the Mac](https://github.com/jedimatt42/tipi/blob/main/emulation/local/README.md), or
  - Connecting to a remote Raspberry Pi TIPI [running in emulation mode](https://github.com/jedimatt42/tipi/wiki/emulation-installation)

### Grommy2 and TePhOS 9t9

The [Grommy2](https://github.com/Speccery/StrangeCart-Doc/blob/main/grommy2/README.md) by Erik Piehl replaces the console's three system GROMs with a board holding four 24K flash banks and 24K of GRAM.  Software switches banks and reprograms the flash through commands written to GROM `>5FF0`.  TiMac emulates the board's documented behavior (it does not run its firmware).  [TePhOS 9t9](https://tephos.com) is an operating system that installs into the Grommy2's flash.

Turn it on with the **Grommy2** menu in the **Emulator** tab of the **Settings** window: **Off**, **On (Firmware 0.7.91)** or **On (Firmware 1.0.20)**.  Turning it on or off resets the console.  Bank 0 starts out as a copy of the console's own GROMs, so the console starts as usual.  The flash is saved on your Mac and survives quitting.  Also in the Emulator tab:
- The firmware version is only the version the board reports: 0.7.91 is what the TePhOS installer expects.  Switching between them doesn't reset the console.  No firmware file is needed, and firmware updates (command 06) are answered with a failure code.
- **A12/A13 wires**: the two optional wires that let the board pick a bank from the GROM address used (TePhOS asks for them; with them it finds its BASIC, Editor/Assembler and Writer).
- **/BANK1** and **/FAILSAFE**: the board's switches, read when it powers up: start from bank 1, or from the recovery GROM.
- **Power Cycle Grommy2**: the board can't see the console's reset, so **Reset** keeps its bank and mode; this returns it to its power-up state.  **Restore Stock GROMs to Bank 0** puts the console's GROMs back in bank 0; it asks first and resets the console.

To install TePhOS, download its release from tephos.com (it is not included with TiMac).  Copy `TEPHOS9T9-8.bin` and `TEPHOS9T9-G.bin` from its `FinalGrom99` folder into your FinalGROM99 folder.  Insert the FinalGROM99, choose **9T9 TEPHOS UPGRADER** and follow its prompts.  **GROMMY2 CONFIG** shows and changes the board's banks and modes.

The **GROM Explorer** can show any Grommy2 bank, and the board's mode and banks are kept in saved states.

### P-Code Card

The P-Code card starts the UCSD p-System in place of the TI title screen, with its own editor, filer and Pascal compiler on disk.  Turn it on in the **Emulator** tab of **Settings**.  TiMac asks first, then resets the console.  It needs:
- `ti99_pcode.zip` in your ROMs folder
- the 32K memory expansion and any of the disk controllers
- the TIPI off, or at CRU address `>1200` or above.  Below the disk controller, it keeps the p-System from finding any disk.

Insert your p-System disks before turning the card on, because the p-System looks for them as it starts.  That takes about half a minute, unless **Emulator > Speed** is set to Maximum.  **H(alt** returns to the TI title screen.

The Disk Explorer and Quick Look list the files on p-System disks.  The Disk Explorer can also import, rename and delete them (see **Disk Explorer**).

### RS232/PIO Cards

Two RS232/PIO interface cards, TI's, CorComp's or Myarc's, can be fitted, in the **Emulator** tab of **Settings**: card 1 at CRU >1300 has `RS232/1`, `RS232/2` and `PIO/1` (also called `RS232` and `PIO`); card 2 at >1500 has `RS232/3`, `RS232/4` and `PIO/2`.  TI's need `ti99_rs232.zip` in your ROMs folder.  **RS232/PIO card type** makes both of them CorComp or Myarc cards instead.  Those need their own DSR in the ROMs folder, a 4K `.bin` or `.epr` file under any name, not in MAME: CorComp's of 1985, or for the Myarc RSIC-1 either its original or DIJIT's corrected one (used when both are there).  They have the same ports and options, but the parallel port is wired differently, so a program that drives the TI card's parallel port itself needs the TI cards.  A program can read from `PIO` too: open it as `PIO.EC`, or the card sends back what it reads (and CorComp's DSR then garbles it).

The Myarc card adds `P`, a short name for `RS232/1`, `.BA=19200` (DIJIT's DSR also has 75 and 31250), and two `PIO` options for printers: `.HS` holds the strobe until the printer answers, and `.IB` is for a printer with an inverted busy line.  TiMac's connections aren't inverted, so with `.IB` the TI waits forever.  The card's software numbers ports by the order it finds the cards, so with card 2 alone the TI calls its ports `RS232/1`, `RS232/2` and `PIO/1`, and so does TiMac.  TiMac asks first, then resets the console.

Each port is connected to something on the Mac in **Window** > **Serial Explorer**.  Connections are remembered when TiMac quits, but aren't part of saved states.
- **File**: what the TI sends is written to a file (appended to it, or replacing it when you connect).  An input file is read once, when you connect, and the TI receives it.
- **Named pipe**: a FIFO the TI writes to, and one it reads from, for programs on the Mac (`cat RS232-1.out`, `echo HELLO > RS232-1.in`).  TiMac makes them if they don't exist.  Choose a pipe, then allow its folder.
- **Serial device**: a USB serial adapter (`/dev/cu.*`), set to the baud rate, data bits, parity and stop bits the TI programs (pseudo-terminals such as `/dev/ttys001` can't be opened).  The TI's RTS drives the adapter's RTS; DTR is held on.  Turn on **Hardware handshake** to let the adapter's CTS hold the TI back when the other end isn't ready (leave it off with 3-wire cables, which leave CTS off).
- **TCP connect** to a host and port, or **TCP listen** on a port for one client at a time (`nc localhost 2323`, or a telnet BBS).
- **Null modem to port**: wires two of the TI's own ports together, such as `RS232/1` and `RS232/3`.
- **Loopback plug**: what the TI sends comes back to it.
- **Printer (Epson FX-80)**: an emulated dot-matrix printer, with its text styles and bit-image graphics.  A job ends when the TI sends nothing for some seconds (5 by default), or with **Print Now**.  Pages go to a Mac printer you choose, with no dialog, or to PDF files in a folder.  Each 11-inch page of the emulated paper is printed at 91% so it fits between ½ inch margins at the top and bottom, which most printers can't print on.

Serial ports run at the rate the TI programs, so 9600 bps is about 1 KB a second.  The TI never misses a byte: one waits until the TI has read the one before.

### Favorites

A favorite keeps a whole setup: every setting, and the cartridge, disks, drives and tapes inserted.  It doesn't keep the running program; use **Save State…** for that.

- **Favorites** > **Add Current Setup…** adds what you have now under a name.  Choosing a favorite from the menu (`⌃⌘1` to `⌃⌘9` for the first nine) asks first, then switches to it and resets the console.
- **Update** in the menu replaces the favorite you last switched to or added with the current setup.
- **Manage Favorites…** opens a window to reorder them (drag the handles), rename, duplicate, update and remove them, and shows what each sets up.
- **Export…** there writes a `.tifavorite` file.  Opening it in Finder starts TiMac if needed, shows the setup, and asks whether to switch to it or add it to your favorites.  Quick Look shows the setup too.

A favorite points to your cartridge, disk and tape files; it doesn't copy them.  If one is gone, TiMac says so and sets up the rest.  On another Mac the settings apply, but macOS won't let TiMac find the files, so insert them yourself and update the favorite.  Your ROMs folder, keyboard and joystick controls, breakpoints, window size and recent files aren't part of a favorite.

### Library

**Window** > **Library** (`⇧⌘L`) keeps your cartridges, FinalGROM 99 images, disks, tapes and manuals in one folder that you can search, and opens them with the hardware they need.  Choose a folder with subfolders named `carts`, `FinalGROM99`, `disks`, `tapes` and `manuals`, or an empty one to start with.

- **Add** files, folders and zip archives by dragging them onto the window.  TiMac works out what each one is and where it belongs, and shows you before it copies anything.  To change a category there, type the start of its name and TiMac completes it, or pick it from the list.  **Category for All…** sets it for everything at once.  With more than one file, or a zip that has several, you can link them as a set there too; type the name of a set you have, and they join that one.  Files you already have are left out.  When a title is there in another version, choose to keep both, replace it, or skip it.
- **Categories** are the folders inside: moving an item to another category moves its file.  Drag items onto a category in the sidebar, or right-click them and choose **Move to Category…**.  Double-click a category's name in the sidebar to rename it, or right-click it and choose **Rename Category**; collections, further down the sidebar, are renamed the same way.  A collection goes away when you have moved everything in it to categories; its folder goes to the Trash once no files are left in it.  Drag a category onto another to put it inside, or onto the **Categories** heading to move it back out.  Add your own by typing a new name, and add any number of tags.
- **Search** looks in names, notes, the names of categories, collections and sets, the files on each disk, the text of manuals, and your pictures: their captions, the words in them, and what they show, such as “spacecraft”.  TiMac reads your manuals in the background, scanned ones too, which can take hours the first time; **Pause Reading** stops it until you choose **Library** > **Go On Reading Manuals**.  Categories, collections and sets with a matching name are listed above the results: click one to see everything in it.
- **Sets** keep a cartridge, its manual and its disks together.  TiMac suggests sets for you to accept or reject, or select items and choose **Link as Set…**.  To add to a set, drag items onto it in the sidebar, or right-click them and choose **Add to Set…**.  You can also make or add to one while adding files.
- **Open** (or double-click) sets TiMac up for an item or a set: it turns on the hardware it needs, puts in the cartridge, disks and tape, opens the manual, and resets the console.  It says what it turned on, and what is only a guess: confirm or reject those under **Hardware Needed** in the item's details, where **Add Hardware** sets what TiMac didn't guess, such as a Geneve 9640.  Disks with only Geneve MDOS programs open on the Geneve, which needs MDOS to start: put it on the PFM 512, or link a boot disk before it in a set.  To always open one on the GenMod, or from the PFM 512, add **Geneve 9640 GenMod** or **Geneve PFM 512** with **Add Hardware**.  To open an item with every setting of a favorite instead, choose the favorite under **Settings** in its details: the favorite's own cartridge and disks stay where the item's don't go.  **Return to Previous Setup** brings back what you had.  **Insert** only puts the item in, and leaves the rest alone.
- **Pictures** of the box, label or screen can be dropped on an item's details.  While something from the library is running, **View** > **Attach Screenshot to Library Item** (`⌃⌘P`) adds the screen to it.  A picture whose kind is **MBX keypad overlay** goes behind the keys of the **MBX Keypad** window when you open the item.
- **Library** > **Export Catalog…** at the bottom of the window writes the whole list as a CSV file for a spreadsheet.

Files you replace or remove go to the Trash.  An inserted disk, tape or cartridge has to be ejected before it can be moved, replaced or removed.  Everything TiMac knows about your library is in `Library.sqlite` in its folder, so back that file up with the rest.

### Clipboard and Clock Devices

Turn on **Clipboard and clock devices** in the **Emulator** tab of **Settings** (TiMac asks first, then resets the console).  They work as Classic99's do:

- `CLIP` is the Mac clipboard as a text file.  `LIST "CLIP"` copies a program to it, and `OPEN #1:"CLIP",INPUT` reads its lines.  `OUTPUT`, `APPEND` and `UPDATE` work too; the clipboard changes when the file is closed.  Each record ends a line, unless you open `CLIP.NOCR` or `CLIP.NOLF`.  Lines longer than the record length (80 unless you give another) are split.  `OLD`, `SAVE` and `INTERNAL` files aren't supported.
- `CLOCK` gives the weekday (0 is Sunday), the date and the time: `OPEN #1:"CLOCK"`, then `INPUT #1:A,B$,C$`.  It can't be set.

While they're on, any TI program can read and replace the Mac clipboard.  macOS may ask you to allow it.

### Thermal Printer

The TI Thermal Printer (PHP1900) is a sidecar on the console's side.  Attach it in the **Emulator** tab of **Settings**; it needs `ti99_thermal.zip` in your ROMs folder, and TiMac asks first, then resets the console.  The TI calls it `TP`: `LIST "TP"` prints a program, and `OPEN #1:"TP",OUTPUT` then `PRINT #1:` prints from one (the printer only takes `OUTPUT`; without it the TI reports I/O error 03).  Lines are 32 characters.  Some games print their own screen, such as A-Maze-Ing with **FCTN-P** after a game.

**Window** > **Thermal Printer** shows the paper as it prints, at its printed size or zoomed 2× or 3×.  Hold **Paper Feed**, or hold **End** (fn-→; you can change it in **Settings** > **Keyboard**) in the emulator window, to feed paper, as the button on the printer does.  A job ends when the TI prints nothing for some seconds (5 by default), or with **Print Now**; **Discard Job** throws it away.  Choose where jobs go with **Print to**: a Mac printer, with no dialog, or PDF files in a folder.  The roll is printed at its real size, 10 inches to a page, centered on Letter paper between ½ inch margins at the top and bottom.  Paper fed with nothing printed isn't printed.

### Milton Bradley MBX

The MBX adds a keypad, analog joysticks, speech and voice recognition to the games made for it.  To use it:
1. Put `mbx_MM52664MBX-N_ROM.bin` in your ROMs folder
2. Set **Joystick Port** to **MBX** in the **Joysticks** tab of **Settings** (not on a Geneve 9640).  The MBX says "Ready"
3. Open **Window** > **MBX Keypad** (`⌥⌘K`)

In the **MBX Keypad** window:
- Click the keys.  Games read the keypad only once or twice a second, so a click takes a moment to act.
- **Choose Overlay...** puts a scan of a game's keypad overlay behind the keys.  To have the **Library** do it whenever you open the game, add the scan to the game's pictures there and set its kind to **MBX keypad overlay** (TiMac does that itself if the file's name has "overlay" in it).  Opening an MBX game without one takes the last game's overlay away.
- The sliders turn the joysticks' knobs, and **Trigger**, **1**, **2** and **3** are their buttons.
- **Use the Mac's microphone as the headset** is for voice commands.  macOS asks for permission the first time.  Use headphones, so the game doesn't hear itself.
- **Power Cycle** turns the MBX off and on, which clears its trained words.

The keyboard's joystick keys move the sticks.  On a game controller, the left thumbstick is the stick, the right thumbstick the knob (it points where you push, and stays there when you let go), `A`, the shoulders and the triggers the trigger, and `X`, `Y` and `B` buttons 1, 2 and 3.  To change what the buttons do, open the **Joysticks** tab of **Settings** while the MBX is on the joystick port.

MBX cartridges need their full 16K ROM and the `mbx` board with its RAM in the `.rpk`.  One that hangs with a steady beep after you choose it from the menu is an incomplete copy.

If your Mac's sound output also has a microphone (a USB headset, for example), macOS asks for the microphone the first time TiMac starts, even without an MBX, and TiMac waits for your answer.  If you don't use voice commands, choose **Don't Allow**: sound still works.  You can change it later in **System Settings** > **Privacy & Security** > **Microphone**.

### SID Master 99

The SID Master 99 (circuit by Marc Hull, board by Jim Fetzner, 2010) adds the Commodore 64's SID sound chip to the TI.  Turn it on with **SID Master 99** in the **Emulator** tab of **Settings**, and pick its chip: **6581** (the original, with its darker, less predictable filter) or **8580** (the later chip, with a cleaner filter).  Both take effect at once, without a reset.  The chip is emulated by [libresidfp](https://github.com/libsidplayfp/libresidfp), the reSIDfp engine from the libsidplayfp project.

The card has no DSR.  Programs write the SID's registers at `>5800`–`>5836` (even addresses).  As on the real card, any CRU access at `>1000` or above (a disk controller, the TIPI or another card) switches it off and resets the SID, and the next CRU access below `>1000` (the console's keyboard scan, for example) switches it back on.  SID players and demos made for the card, such as SID PLAY:99 and the Rob Hubbard tunes on the FinalGROM99, play as on the hardware.

The SID mixes in at the same level as the console's sound chip and follows the volume setting.  The **Sound Explorer**'s **SID** tab shows its registers and its **Scope** tab its output, and saved states keep its exact state.

### FORTi

The FORTi card adds four more of the console's TMS9919 sound chips: 12 more tone channels and 4 more noise channels.  Turn it on with **FORTi Sound Card** in the **Emulator** tab of **Settings**; it takes effect at once.

The card has no DSR.  Programs write chip 1 at `>8402`, chip 2 at `>8404`, chip 3 at `>8408` and chip 4 at `>8410`, and several chips at once at the sums (`>8406` writes chips 1 and 2).  The console's chip answers all of `>8400`–`>87FF`, so it hears every write too, as on the hardware.  Chips 1 and 3 play on the left and 2 and 4 on the right, each as loud as the console's chip.  The **Sound Explorer**'s **FORTi** tab shows the four chips, and saved states keep them.

FORTi music written in TI Forth reads its disk with sector calls.  A TIPI at CRU `>1000` answers those calls before the disk controller does (its DSR does this on the hardware too), so turn the TIPI off or move it above `>1100` for those disks.

### PGRAM and HSGPL cards

Two expansion box cards that hold cartridges.  Both are off by default; turn them on in **Settings** > **Cartridges**.

- **PGRAM** (72K) and **PGRAM+** (192K): battery-backed RAM that acts as a cartridge's GROMs and ROM (the PGRAM+ has four sets of GROMs), with a clock.  The card needs its loader disk (`PGSYSTEM`), which isn't included.  TiMac keeps the RAM when you quit; **Clear RAM…** erases it.
- **HSGPL**, SNUG's High-Speed GPL card: flash for 16 cartridges and its DSR, and 128K each of GRAM and cartridge RAM.  Its flash starts empty.  **Load flash chip** fills a chip from a 512K image, or from MAME's nvram file of it.
  - Switch at **Flash**: the console uses its own GROMs, for filling the card.
  - Switch at **Normal**: the card replaces the console's GROMs, so the console starts only when they are in its flash (in all 16 banks).

### GRAM Kracker

The GRAM Kracker by Miller's Graphics plugs into the cartridge port and has its own slot for a cartridge.  It holds 64K of GRAM that can stand in for every GROM (the console's GROMs 0–2 and a cartridge's GROMs 3–7), two 8K RAM banks at `>6000`, and a loader that copies cartridges and the console's GROMs to and from disk.

Turn it on with **Cartridges > Enable GRAM Kracker** or in the **Cartridges** tab of the **Settings** window.  While it's in, the **Cartridges** menu also has its switches and GRAM items.  Turning it on or off resets the console; any inserted cartridge stays in its slot.  The loader comes from MAME's `ti99_gkracker.zip` (`gkracker.bin`) in your ROMs folder; without it, the GRAM Kracker works with the loader switched off.  Its contents are saved on your Mac and survive quitting, in MAME's 80K format.  The five switches change at once, as on the real thing:
- **Switch 1**: **GK Off** hides GRAM 3–7 and the RAM banks; **Normal** shows them.
- **Switch 2**: **GRAM 0** replaces console GROM 0; **Op Sys** keeps the console's.
- **Switch 3**: **GRAM 1–2** replaces console GROMs 1 and 2; **TI BASIC** keeps the console's.
- **Switch 4**: **Bank 1** or **Bank 2** at `>6000`, writable; **W/P** write-protects them, and writes to `>6000`/`>6002` select the bank, as Extended BASIC's do.  W/P also protects GRAM 0.
- **Switch 5**: **Loader On** puts the loader in GROM 1 (the menu shows **GRAM KRACKER** in place of TI BASIC).

A cartridge in the slot wins wherever it has a GROM or ROM, as on the real GRAM Kracker, so remove it (Cartridges > Remove Cartridge) before **Init Module Space** or **Load Module**: with a ROM cartridge in the slot, the loader's RAM check reads the cartridge's ROM and stops with **Write protect active**.  **Clear GRAM…** erases everything back to the self-test menu a new GRAM Kracker shows.  **Save GRAM…** writes the GRAM and both RAM banks to a file (the 80K `gkracker.nvram` format MAME uses), and **Restore GRAM…** (or **Cartridges > Restore Recent GRAM**) loads one back and resets the console.  The Quick Look extension previews a saved GRAM file: select it in the Finder and press the space bar to see what each GRAM and RAM bank holds (the programs, DSRs and subprograms in its header).  The GROM Explorer edits GRAM, and saved states keep its contents.

### IDE Card

Thierry Nouspikel's IDE card holds two IDE hard disks (master and slave), 512K of battery-backed SRAM for its DSR, and a clock chip.  TiMac runs Fred Kaal's IDE DSR (v18 tested), which gives devices `IDE1`–`IDE8`, `CALL` subprograms such as `IDEDIR`, `IDEST`, `IDETD` and `IDESC` in Extended BASIC, and DSK1 emulation; his Du2k utility initializes and partitions the disks, Dm2k copies files, and CopyFat copies V9T9 files and disk images from a FAT16 or FAT32 drive (a raw image made on the Mac).  **The DSR and utilities are not included with TiMac.**

Turn the card on in the **IDE card** group of **Settings > Disks**.  Its CRU address is `>1000` by default (`>1200` or another free one when the TIPI holds `>1000`), and the clock chip is a bq4847 (the default), bq4852, bq4842 or RTC-65271; the DSR drives the bq4847 and bq4852.  Changing the card resets the console; TiMac asks first.  The clock keeps time from the Mac's clock plus whatever the TI sets, so it runs while TiMac is quit.

The card has no ROM: the DSR is loaded into the SRAM once, from Editor/Assembler option 5 with `DSK1.IDELOAD` from its disk.  Choose where its files are, type the card's CRU digit, and the loader probes the clock, loads the pages and sets the DSR options.  The SRAM is saved on your Mac and kept between launches, as the card's battery would.  **Import SRAM…** loads an SRAM image, and **Clear SRAM…** erases it.

Each drive is a raw image (`.img` or `.hda`, 512-byte sectors) or a MAME CHD with 512-byte sectors.  Insert and eject them in the settings, from the **Disks** menu (**IDE Master** and **IDE Slave**), or with the title bar's drive icons, which show the IDE drives' reads and writes after the other drives.  **New IDE Image…** creates a raw image of 16, 32, 64, 128 or 260 MB that already holds an empty volume, ready for `SAVE IDE1.NAME`.  A drive with a Du2k partition table (up to 8 partitions on the two drives) is one `IDE` device per partition, numbered from the master's first partition.

The Disk Explorer lists each IDE device under **IDE card**, with its catalog and sectors and the ATA commands in its log, and adds **IDE** and **Clock** tabs while the card is on (see **Disk Explorer**).  Saved states keep the card, its SRAM and its drives' registers.

The Quick Look extension previews IDE drives saved as `.hda` or `.chd`: select one in the Finder and press the space bar to see each partition's catalog.  It doesn't preview `.img` files, because macOS treats them as Mac disk images.

### SCSI Card

Western Horizon Technologies' SCSI host adapter takes up to seven SCSI devices, hard disks and CD-ROMs, at SCSI IDs 0–6.  The TI calls the disks `SCS1` (ID 0) to `SCS7` (ID 6), with subdirectories, as `SCS1.DIR.FILE`.

1. Put the card's ROM in your ROMs folder: `ti99_whtscsi.zip` (DSR 1.5; `ti99_complete.zip` has it too), or the 64K DSR 1.6b `.bin` under any name.  **They are not included with TiMac.**
2. Turn the card on in the **SCSI card** group of **Settings > Disks**, where you also choose its CRU address (`>1200` by default) and its DSR.  Changing the card resets the console; TiMac asks first.
3. Choose **Disks > New SCSI Image…** for a hard disk of 16, 32, 64, 128 or 260 MB that already holds an empty volume, or insert an image with **Disks > SCSI ID 0 (SCS1) > Insert Hard Disk or CD…**.

Hard disks are raw images (`.img` or `.hda`) or uncompressed MAME CHDs, with 512-byte sectors.  CDs are `.iso` files, or `.cue` sheets with their `.bin` files in the same folder; TiMac asks for that folder once, because macOS only lets it read files you chose.  Reset the console after changing a disk the TI has already used: the DSR remembers its directories.

The DSR also answers to `WDS1`–`WDS8`.  With the Myarc HFDC fitted too, the card at the lower CRU address gets `WDS1`–`WDS3`.  Programs that use the DSR's sector routines, such as Wolfgang Bertsch's CD Commander and CD Manager, also reach the first card that has them, so set the SCSI card to `>1000` to use those with the HFDC.  Both need a VDP with 80 columns (see **VDP**).

The TI has no file access to CDs: programs like those two read them.  CD audio tracks play through TiMac's sound when a program asks the drive to play them.  With DSR 1.6b, the **Block mode transfers** switch makes it move sectors with the card's fast DMA.

The card also works on the Geneve 9640 and GenMod, where MDOS calls the disks `SCS1:` and up (`ASSIGN G=SCS1:`).  Keep its CRU address above the disk controller's.  With boot ROM 2.00 and the card at `>1200`, MDOS starts from `SCS1` with no floppy; [docs/geneve.md](docs/geneve.md) has the steps.

The Disk Explorer lists each hard disk under **SCSI card**, puts the SCSI commands in its log, and adds a **SCSI** tab while the card is on (see **Disk Explorer**).

### CF7+ and nanoPEB

Jaime Malilong's CF7+ and nanoPEB keep DSK1–DSK3 on a CompactFlash card.  The card holds numbered 400K volumes; `CALL MOUNT(drive,volume)` puts one in a drive, and `CALL FORMAT(volume)` erases one.  The card remembers its mounts.  The nanoPEB also has a serial port, `RS232`, which you connect in the Serial Explorer.  TiMac emulates the version 1 nanoPEB, not version 2 (`COM1`).

1. Put the adapter's ROM in your ROMs folder: `CF7A+ DSR.bin` (8K) or `NanoPEB EEPROM Dump.bin` (128K).  **They are not included with TiMac.**
2. In **Settings > Disks**, set the disk controller to **None**, then choose the **CompactFlash adapter**.  This resets the console; TiMac asks first.
3. Choose **Disks > New CF Card Image…**, or insert an image of a real card (`.cf7`, `.img` or `.raw`) with **Disks > CF Card > Insert CF Card…**.

To make an image of a real card, copy the whole card to a file with `dd` in Terminal.

The adapters sit at CRU `>1100`, like the disk controllers, and the CFMGR and XMOUNT utilities only work there.  To keep a TI or CorComp controller too, put the adapter at `>1000`: the card at the lowest address answers DSK1–DSK3.  The Myarc controllers don't allow that, so with one of them the adapter goes above `>1100` and the controller answers DSK1–DSK3.  The nanoPEB's serial port takes the place of RS232/PIO card 1.  CFMGR comes in different versions for the CF7+ and the nanoPEB; the wrong one hangs.  CF2K works only with the nanoPEB in TiMac, because it looks for the real CF7+'s PIO port, which TiMac doesn't emulate.

The Disk Explorer lists the card as **CF**.  Pick a volume by number or name; names show which DSK drive a volume is in.  While paused you can change its files, or replace the volume with a floppy image with **Load Disk into Volume…**.  **Export Disk…** saves it as a 400K `.dsk`, which other CF7+ tools read but floppy drives don't.  Quick Look shows the volumes of a `.cf7` file.

## Settings

The **Settings** window (`⌘,`) has these tabs:
- **Emulator**:
  - **Console**: TI-99/4, TI-99/4A, TI-99/4QI, TI-99/4A with EVPC, SGCPU (TI-99/4P), TI-99/8 or Geneve 9640 (see **Consoles**).
  - **Turbo** and **TI mode** (Geneve 9640 GenMod only): the GenMod's two switches.  Turbo runs the MEMEX card's memory without wait states, and works at any time.  TI mode uses the Geneve's own 512K for the first 512K, which MDOS's `GPL` program and so TI-99/4A software needs; off, that's MEMEX memory too, and faster with Turbo.  Changing it resets the machine.
  - **Boot ROM** (Geneve only): version 0.98 (the usual one; the GenMod has none), 1.00 or 2.00, or **PFM 512** or **PFM 512A**, the 512K flash memory that replaces the ROM.  A new PFM holds a copy of boot ROM 2.00, so it starts MDOS 7.30 or later from disk.  To put MDOS in it, run the tools in the `PFM` folder of the MDOS distribution: `PFMCOREUP COREV802`, then `PFMSYS SYSTEM-SYS`, and reset.  Hold the space bar during a reset for its boot menu.  `PFM512F DSK2.` copies a 360K disk to its flash disk; `REMAP 6T` and `ASSIGN F=DSK6:` make that drive F.  **Erase PFM…** makes it as new, for when the Geneve no longer starts from it.
  - **Grommy2**: fits the Grommy2 board, with its firmware version, wires and switches (see **Grommy2 and TePhOS 9t9**).
  - **Single-step debugger board** (off by default): acts like the single-step hardware people added to their consoles.  While it's on, the Editor/Assembler's DEBUG program's `S` command steps one instruction, even in the console ROM; `E` still runs freely.  DEBUG turns the board on for one step through CRU >13C0, and the board sends LOAD after that instruction.  It does nothing for programs that don't use that CRU bit.  See **Editor/Assembler DEBUG**.
  - **Classic99 debug opcodes** (off by default): lets a program control TiMac with the same extra opcodes as Classic99: `>0110` sets normal speed, `>0111` and `>0112` maximum speed, `>0113` pauses as a breakpoint does, and `>0114` quits TiMac.  `>012r` prints register *r* to the CPU Explorer's **Debug Log**: follow it with `>1001` (a `JMP` over the next word) and the address of a zero-terminated `printf` format, using `%d`, `%u`, `%x`, `%X` or `%c`.  A real TMS9900 does nothing for all of these.
  - **RS232/PIO card 1 (>1300)** and **RS232/PIO card 2 (>1500)**: fit the RS232/PIO cards (see **RS232/PIO Cards**).  **RS232/PIO card type**: **TI** (the default), **CorComp** or **Myarc**, for both.
  - **Thermal Printer (>1800)**: attaches the TI Thermal Printer (see **Thermal Printer**).
  - **Clipboard and clock devices (CLIP, CLOCK)** (off by default): see **Clipboard and Clock Devices**.
  - **P-Code card**: fits the P-Code card (see **P-Code Card**).
  - **Volume**, with a test beep.
  - **Enable Speech Synthesizer** and **Play Cassette Audio** (both on by default).
  - **Appearance**: Light, Dark or Auto (follows macOS).
  - **Explorer Windows Update**: how often the **Explorer** windows refresh while the emulator runs (see **Explorers**).
- **Keyboard**: how `ALPHA LOCK` follows `Caps Lock`, and which Mac keys press each TI key (see **Keyboard**).
- **Joysticks**: **Joystick Port** and **Alpha Lock Blocks Joystick Up**, and the Mac keys and game controller buttons that work the joysticks (see **Joysticks and Mouse** and **Milton Bradley MBX**).
- **Video**: the video display processor and the refresh rate (see **Video Display Processors**), whether to show more than 4 sprites on a line (for the TMS9918, TMS9918A and built-in VDPs; games may use the limit to hide sprites), the display filter, scanlines and how dark they are, and whether screenshots and movies include them.
- **Memory**:
  - **Memory Expansion**: None, 32k (the default), a 1, 2, 4, 8, 16 or 32 MB SuperAMS, or a Myarc 128K or 512K card at CRU >1000 or >1900 (if the TIPI is at >1000, the card goes at >1900; needs `ti99_myarcmem.zip` in the ROMs folder; its DSR is adjusted for the address you pick).  **Keep RAM when off** saves the card's RAM, and so its RAM disk, to a file between launches, like the later card that had its own external power supply; Clear RAM… erases it.  From Extended BASIC, partition the card before using the `RD` device: `CALL PART(32,400,80)` on the 512K card (32K for BASIC, a 400K RAM disk, 80K print spooler; the three must add up to 480), or for example `CALL PART(32,64,32)` on the 128K card (adding up to 96).  Myarc Extended BASIC II (its 128K O.S. from a SuperSpace cartridge and the `128KOS` disk) needs the card at >1000.  Or a CorComp 256K or 512K card at CRU >1000 or >1400 (the second card, DSK6), with its DSR v3.1 or v2.42: needs the DSR's `.bin` file in the ROMs folder (note that these roms are separate, and are not part of the MAME `ti99_complete.zip` ROM collection.)  Its RAM disk is DSKR (and DSK5, or another number with `DELETE "SD.n"`): 224K on the 256K card, 480K on the 512K.  `CALL RAMGR` (v3.1) or `CALL RMGR` (v2.42) in TI BASIC runs its manager.  It also has **Keep RAM when off** and **Clear RAM…**.  Or a Foundation 128K card, always at CRU >1E00: needs its DSR in the ROMs folder: an 8K `.bin` or `.rom` file, any name, not in MAME.  There are three, and **Foundation DSR** picks one: **Disk File Emulator** (`DSKX` and `MEM96`, the default), **Memory files** (`MEM96` only) or **Myarc RAM disk** (`RD`).  If the one you picked isn't in the folder, TiMac uses another.  Its first 32K is the memory expansion, and BASIC programs can use the rest as a file of fixed-length records: `OPEN #1:"MEM96",FIXED 64,INTERNAL,RELATIVE` for all 88K, or `MEM96A`, `MEM96B` (32K each) and `MEM96C` (24K).  Run `DELETE "MEMINIT"` first.  Keep `MEM96` record numbers below 11\*INT(8192/record length): past that the card's DSR overwrites itself, a limit of the DSR.  With the older DSR, `MEM96C` has the same problem past 3\*INT(8192/record length).  With the `DSKX` DSR (Foundation's Disk File Emulator), the same RAM is also a small RAM disk of three files, up to 32K, 32K and 24K: `SAVE DSKX.NAME`, `OLD DSKX.NAME` and `RUN "DSKX.NAME"` work, and so do sequential and relative data files.  `DELETE "MMM"` opens its Memory Map, which lists the files and can delete or rename one (type its number, then Enter); FCTN-9 leaves it.  The older DSR has only the `MEM96` files.  The Myarc RAM disk DSR (`F-XB212.ROM`) is Myarc's, changed to fit this card: `CALL PART(32,64,32)` in Extended BASIC sets the sizes (32 for BASIC, then the RAM disk and the spooler, which must add up to 96; this DSR leaves the spooler out, so `CALL PART(32,96,0)` gives it all to the RAM disk), then `SAVE RD.NAME`, `OLD RD.NAME` and data files work, and `CALL RDDIR` lists them.  It also runs Myarc Extended BASIC II 2.12, from a SuperSpace cartridge and its `128KOS` disk.  Its RAM is lost when TiMac quits.  Changing it resets the console; TiMac asks first.
  - **Horizon RAMdisk 4000B**: CRU address, RAM chips (128K or 512K, 0–32 of them), ROS size (8K or 32K), an optional 32K expansion on the card (with Memory Expansion None), and RAMBO (maps Horizon pages at >6000–7FFF).  **Split** makes it two RAMdisks at two CRU addresses, each with its own ROS and drives, or puts it in the Phoenix mode for old Geneve software; each half has its own chip sockets, so use more than 8 chips.  With current MDOS on the Geneve, leave Split at None.  **Hide switch** takes the RAMdisk off the bus at once, keeping its RAM, for example to start the TI when its ROS is damaged.  Its RAM is saved to a file and kept between launches; Clear, Save and Restore RAM buttons.  Its ROS 8 needs a 32K expansion that is already on when the Horizon powers up, or the console hangs at the title screen.  The 32k choice and the Myarc card are on from the start; the CorComp card turns its RAM on only during its own power-up, which goes in CRU order.  So with both the CorComp card and the Horizon, give the Horizon a higher CRU address than the CorComp: with the CorComp at >1000, the Horizon's default >1200 works; with the CorComp at >1400 (when the TIPI has >1000), set the Horizon to >1600 or higher.
- **Disks**: the disk controller: None, TI Disk Controller, CorComp Disk Controller, CorComp Disk Controller Rev A, Myarc Disk Controller or Myarc HFDC (see **Disks**). With a CorComp card, its DSR: CorComp v8.9, or on Rev A Millers Graphics of October 23 or October 11, 1986, each also with the TI title screen left alone; and on both cards CorComp's 1984 DSR, with its menu screen or the TI title screen (all but the first need their `.bin` files in the ROMs folder; resets the console). With a CorComp card, each drive's head step (15, 10, 6 or 3 ms; the card's DIP switches). With the Myarc Disk Controller, its chip (WD1770 or WD1772; resets the console), the Turbo switch and each drive's head step (6 ms, or 20 ms on the WD1770 and 2 ms on the WD1772).  The **IDE card** group fits the Nouspikel IDE card (see **IDE Card**).  The **CompactFlash adapter** group fits a CF7+ or nanoPEB (see **CF7+ and nanoPEB**).
- **TIPI** (see **TIPI**).
- **Cartridges**: the **FinalGROM99**'s modules folder, the **StrangeCart**'s image, flash image and SCD1 folder, and the **GRAM Kracker**, with its five switches, and Clear, Save and Restore GRAM (see their sections).
- **Updates** (see **Updates**).
- **ROMs**: the folder with the ROM images, and which ROM sets were found in it (see **Installation**).

Where a setting is a file or folder, **Reveal in Finder** shows the one you chose, and **Choose New…** or **Choose New Folder…** picks another.

## Editor/Assembler Programs

TiMac can load an Editor/Assembler program straight into memory and start it, without a disk or the Editor/Assembler's menus.  It takes option 3 object files (an assembler's output, such as `xas99.py -R game.a99 -o game.obj`), plain or compressed, and option 5 program files, as plain Mac files or in TIFILES format.  Memory expansion is needed (**Settings** > **Memory**).

- Choose **Load E/A Program…** from the **Emulator** menu (or a recent one from **Load Recent E/A Program**), or open the file with TiMac in the Finder.  TiMac asks first, because loading replaces the program that is running.
- For a file on an inserted disk, select it in the Disk Explorer's catalog and click **Load into Memory…**.

Object files chosen together are linked into one program.  Each load starts afresh.  A program starts at the entry named by its `END` line; if it has none, TiMac asks which of its `DEF`s to start, or loads it without running.  If the emulator is paused, it stays paused at the first instruction, ready for the CPU Explorer.

Object files that use the Editor/Assembler's utilities (`VMBW`, `KSCAN`, `DSRLNK` and so on) need the Editor/Assembler cartridge inserted, since TiMac copies them from it.  Other programs run with any cartridge, or none.

An option 5 program can be several files, each named one character higher than the last (`GAME`, `GAMF`, or `GAME1.tfi`, `GAME2.tfi`).  Choose any one of them, and TiMac finds the rest in the same folder; macOS may ask you to allow access to it.

### Labels from your source

TiMac can show your program's labels in place of addresses: in the CPU Explorer, the Memory Explorer's disassembly and the **Breakpoints** window.  `DEF`s always show.  For the rest, have [xas99](https://github.com/endlos99/xdt99) write a listing or a symbol file along with the program:

- `xas99.py -R game.a99 -o game.obj -L game.lst -S`: a listing, the better choice.  It has the local labels (`!loop`), and tells labels from `EQU` numbers.
- `xas99.py -R game.a99 -o game.obj -E game.sym`: a symbol file.

Other tools' files work too:

- **Asm994a** and **A99** listings, with source lines.
- **GenLINK**, on a Geneve: the file its `DEBUG` command writes, with every label GenASM's `G` flag kept, or its list file with `SYMTAB`'s output.  A **GenASM** list file (`S` flag) works too, once its program is loaded.  Export them from the disk with the Disk Explorer.
- **GCC for the TMS9900**: the linked `.elf` file, which TiMac checks against the program or cartridge, or the linker's map file (`-Map`), which has no code to check.  GCC's own labels (`L12`) are left out, and there are no source lines.

There are three ways to load them:

- Choose them together with the program in **Load E/A Program…**.
- Keep them beside the program with the same name (`game.lst`, `game.sym` or `game.equ`).  TiMac loads them by itself when macOS lets it read the folder.
- Choose **Load Symbols…** from the **Emulator** menu once the program is loaded.

For linked object files, load each one's listing: TiMac works out where each was loaded.  A listing that doesn't match the program in memory is refused; assemble the program again and load both.  Labels stay until you load another program or choose **Remove Symbols**.

**Load Symbols…** also takes a listing of the console ROM, such as TI's own assembler listing of its source (`con4ar0.txt`; TiMac doesn't include it).  The TI-99/4A's and TI-99/4QI's ROM then shows TI's labels, for example `TRYAGN` where the GPL interpreter fetches each instruction.  These stay when you load a program, whose own labels come first, until you choose **Remove Symbols**, and TiMac loads the listing again each time it starts, so keep the file.  A listing that doesn't match the console's ROM is refused, and the labels are hidden while you use a console it doesn't match.

It takes a listing of the console's GROMs too: TI's GPL source, assembled 08/25/82 with GPL Assembler 79.150, as one text file (TiMac doesn't include it).  The GPL Explorer, the GROM Explorer's disassembly and the **Breakpoints** window then show TI's names, for example `EXEC20 CASE @ERRCOD+1`.  On the TI-99/4QI, labels show only where its GROMs hold the same code.

Listings of a cartridge work the same way: its ROM (an xas99 listing, or one in the TI assembler's format) and its GROMs (an xga99 listing, or one in the same format as the console's).  Insert the cartridge first, then load them.  The labels, which the Module Explorer's disassembly shows too, stay while that cartridge is inserted, whether from an `.rpk` or as a FinalGROM 99 image, disappear when you remove it, and come back when you insert it again or restart TiMac.

For a bank-switched cartridge, load the listing of a program that uses xas99's `BANK` (assembled with `-b`), or the listing of each bank assembled by itself.  TiMac finds which of the cartridge's ROM banks each part is in by its code, so boards with inverted banks work too.  Labels and source lines then follow the bank the program has selected, and the Module Explorer shows those of the bank you pick.  Typing a label in the **Breakpoints** window also sets **Bank** if the label is in only one.  In code that all banks share, an address in another bank gets the name it has in the bank selected now.

For your own GPL program, assemble it with xga99's `-L` and `-S` options, for example `xga99.py -c game.gpl -L game.lst -S`, insert the cartridge it makes, and load `game.lst`.  Without `-S`, an `EQU` that isn't a plain number has no name.  xga99's symbol files (`-E`) are refused, because they have no code to check against the cartridge.

**See your source, with its comments.** Once a listing is loaded, for 9900 or GPL code:

- The CPU Explorer and GPL Explorer show the current instruction's source line under it.
- In the Memory, GROM and Module Explorers, choose **Disassembly**, then check **Listing**.  Your source lines replace the disassembly, with the comments, `EQU`s and labels before each one, and Find searches them too.

Code that no longer matches the listing shows as disassembly.  A symbol file (`-E`) has no source to show.

## Saved States

You can save the complete state of the emulator to a file and restore it later, so you can pick up a game or program exactly where you left off.  The emulator must be paused first (**Emulator** > **Pause**, `⌘P`).  Then choose **Save State...** (`⌥⌘S`) from the **Emulator** menu to save a `.tistate` file.  When a cartridge is inserted, the file is named after it by default; with the FinalGROM99, it is named after the cartridge chosen from its menu.

A saved state contains all of TiMac's settings (console, video processor, peripherals, and so on), and the state of the CPU, memory, video processor (including whether an F18A has been unlocked), sound and speech chips, disk controllers, cassette decks, and cartridge.  The cartridge, disk, and tape files themselves are not copied into the saved state; it refers to the files that were inserted when it was saved, so keep those files where they are.

To restore a saved state, pause the emulator and choose **Restore State...** (`⌥⌘O`) from the **Emulator** menu (or a recent one from **Restore Recent State**), or double-click a `.tistate` file in the Finder.  TiMac asks before restoring, because restoring replaces the program that is running, your settings, and the inserted cartridge, disks, and tapes with the saved ones.  If a disk or tape file has been moved, deleted, or changed since the state was saved, TiMac tells you after restoring: a missing file leaves its drive empty.

A few details are not restored exactly.  A TIPI reconnects from scratch.  The clock on the Myarc HFDC comes back with the time it had when the state was saved.  With a PICO9918 or F18A-class video processor, its startup splash briefly appears again, as it does after a reset.

TiMac also includes a Quick Look extension for the Finder.  If you select a saved state in the Finder and press the space bar, it will show the screen as it was when the state was saved, the cartridge, the console and peripherals, and the disks and tapes that were inserted.

## Reporting Bugs

Choose **Help** > **Report a Bug…**.  The emulator pauses while you describe what happened and how to make it happen again.  **Save Report…** saves a `.zip` file and opens a new GitHub issue with your description filled in; drag the `.zip` file into the issue before submitting it.  The file holds a saved state, the screen, your settings, recent log output, TiMac's latest crash reports from macOS, and the names and checksums of the inserted cartridge, disks, and tapes, but not the files themselves.  Your home folder's name is removed from the text files.

## Updates

TiMac can update itself.  When a new version is available, it shows a window with the release notes and three choices:

- **Install Update** downloads the new version, checks that it was signed by the TiMac developer, and then offers **Install and Relaunch**, which replaces TiMac and starts the new version.
- **Remind Me Later** asks again at the next check.
- **Skip This Version** won't offer that version again.  You'll still be told about later versions.

The **Updates** tab in the **Settings** window has:

- **Check for updates on launch** (on by default).  TiMac checks when it launches, at most once a day.  A check that finds nothing new, or can't reach the server, shows nothing.
- **Include beta versions** (off by default).  Turn this on to also be offered beta (pre-release) versions.  Betas may have bugs that the regular releases don't.
- **Check for Updates Now**, which checks right away and always tells you the result.
- When TiMac last checked, and the version you're running.

You can also check at any time with **TiMac > Check for Updates…**.

## Menus

A list of every menu item.  Items that need a paused emulator, a cartridge, a disk or a tape are greyed out until they can be used.

**TiMac**
- **About TiMac**: the version, copyright, license notices, and acknowledgements.
- **Check for Updates…**: see **Updates** above.
- **Settings…** (`⌘,`)

**Edit**
- **Copy Screen Text** (`⌃⌘C`): copies the characters on the TI screen to the clipboard, one line per row, in the 32, 40 and 80 column modes.  Graphics characters are copied as `·`.  Bitmap and multicolor screens have no text to copy.
- **Paste to TI Keyboard** (`⌥⇧⌘V`, or `⌘V` when the emulator window has focus): types the clipboard's text on the TI keyboard (see **Keyboard**).
- **Stop Pasting** (`⌘.`): shown while pasting; stops typing the rest.
- **Speak Screen** (`⌃⌘S`): reads the TI screen aloud in the Mac's voice.  **Stop Speaking** (`⇧⌃⌘S`) silences it.
- **Speak Screen Changes** (off by default): speaks new text as it appears, such as a program's output and the line you typed.  A program that prints faster than the voice speaks gets ahead of it; **Stop Speaking** skips what is waiting.  Both need a text screen, and a game that draws with redefined letters is read as those letters.  This isn't the TI's Speech Synthesizer.

**View**
- **Screen Size 1×**, **2×**, **4×** (`⌥⌘1`, `⌥⌘2`, `⌥⌘4`): the emulator window's size.  Sizes that don't fit on your screen are greyed out.
- **Enter Full Screen** / **Exit Full Screen** (`⌃⌘F`)
- **Display Filter** and **Scanlines**: how the TI screen is drawn (see above).
- **Save Screenshot…** (`⌥⌘P`): saves the TI screen and its border as a 552×480 `PNG`, as it was when you chose the command.  With **Settings > Video > Screenshots** on, it includes the display filter and scanlines, at 1104×960.
- **Record Movie…** (`⌥⌘R`): asks for a file, then records the TI screen, its border and the sound to an `MP4` movie (552×480, 60 or 50 frames a second) until you choose **Stop Recording** or click the red button in the title bar.  With **Settings > Video > Movies** on, it includes the display filter and scanlines, at 1104×960.  The sound is recorded at the volume you hear, so a silent TiMac records a silent movie.  Pausing the emulator doesn't pause the recording, and quitting TiMac finishes the movie.  If the disk fills up, recording stops and the movie keeps what was recorded, up to the last few seconds.

**Emulator**
- **Pause** / **Resume** (`⌘P`): stops or restarts the emulated CPU.  Sound is muted while paused.
- **Step** (`⌘S`): when paused, runs one instruction.
- **Step Over** (`⇧⌘S`): when paused at a `BL`, `BLWP` or `XOP` instruction, runs the subroutine and pauses when it returns.
- **Step Back** (`⌥⌘S`): undoes the last instruction, while the CPU Explorer's **Record for Step Back** is on.
- **Speed**: how fast the CPU runs: Normal (the real TI's speed), 2×, 4×, 8×, or Maximum, as fast as your Mac allows.  The screen's 60 or 50 frames a second, sound and speech keep their speed.  Pasting uses the maximum until the pasted text has been typed.  Playing or recording a cassette tape always runs at Normal, because the TI times part of it by the screen's frames.  Leave it at Normal for games and anything that depends on timing.  It's saved between launches.
- **Pause When Inactive**: pauses the emulator while you use another app, and resumes it when you come back.  If you paused it yourself, it stays paused.
- **Reset Console** (`⌘R`): resets the console, as if you'd switched it off and on.  TiMac asks first.
- **Reset with Scrambled RAM**: resets the console and fills its memory (scratchpad, memory expansion and video RAM) with random bytes, as a real console's may be at power-up.  Use it to find programs that only work when memory starts out clean.  RAM that a card keeps in a file isn't touched.  TiMac asks first.
- **Load Interrupt**: sends the console's LOAD interrupt, which some programs use to break into a debugger or monitor.  TiMac asks first.
- **Load E/A Program…**, **Load Recent E/A Program**, **Load Symbols…** and **Remove Symbols**: see **Editor/Assembler Programs**.
- **Save State…** (`⌥⌘S`) and **Restore State…** (`⌥⌘O`): see **Saved States**.
- **Restore Recent State**: the last 20 states saved or restored, newest first, and **Clear Menu**.

**Cartridges**
- **Open Cartridge…** (`⌘O`): inserts a `.rpk` or `.bin` cartridge image (see **Cartridges**).
- **Open Recent**: the last 20 cartridges opened, newest first, and **Clear Menu**.
- **Remove Cartridge**: takes the cartridge out and resets the console.  TiMac asks first.
- **Insert FinalGROM99** (`⇧⌘O`) and **Reset FinalGROM99** (`⇧⌘R`): see **FinalGROM99**.
- **Choose FinalGROM99 Folder…**: the folder of modules the FinalGROM99 lists.  With the FinalGROM99 inserted, it asks first and resets the console.
- **Insert StrangeCart**: inserts the StrangeCart with only its firmware's images.  With it already in, it removes the flash image (asking first, since that resets the console).  See **StrangeCart**.
- **Insert StrangeCart with Flash Image…**: asks for a flash image (an SC21 file), then inserts the StrangeCart with it.  With the StrangeCart already in, it switches to the new flash image and resets the console.
- **Insert Recent StrangeCart**: the last 20 flash images used, newest first, and **Clear Menu**.
- **StrangeCart Image**: the StrangeCart's images; choosing one runs it and resets the console (greyed out unless the StrangeCart is inserted).
- **Choose StrangeCart SCD1 Folder…**: the folder that plays the StrangeCart's **SCD1** drive.
- **Enable GRAM Kracker** / **Disable GRAM Kracker**: plugs the GRAM Kracker in or takes it out (it asks first and resets the console).  Then **Switch 1** to **Switch 5**, each a submenu of its positions, **Clear GRAM…**, **Save GRAM…**, **Restore GRAM…** and **Restore Recent GRAM** (the last 20 GRAM files saved or restored, and **Clear Menu**), shown while the GRAM Kracker is in.  See **GRAM Kracker**.

**Disks** (greyed out when **Settings** > **Disks** has no disk controller)
- **DSK1** to **DSK3** (the TI Disk Controller) or **DSK1** to **DSK4** (the CorComp cards, the Myarc Disk Controller and the Myarc HFDC): each submenu shows the disk in that drive, with **Insert Disk…**, **Insert Recent** (the last 20 disks inserted in any drive, and **Clear Menu**), **Eject** and **Show in Finder**.  The **WDS** hard disk submenus have their own **Insert Recent** list.
- **WDS1** to **WDS3** (Myarc HFDC only): the same for hard disk images, with **Insert Hard Disk…**.
- **New Floppy Image…**: creates a blank floppy image of the size you choose, and offers to insert it.  Format it from the TI (for example with the Disk Manager cartridge) before use.
- **New Hard Disk Image…** (Myarc HFDC only): creates a blank hard disk image.

**Tapes**
- **CS1** and **CS2 (record only)**: each submenu shows the tape in that deck and its position, with:
  - **Play** (CS1 only), **Record** and **Stop**.  These work like the deck's buttons: the TI starts and stops the motor when it reads or writes the tape.  **Record** is greyed out for a read-only file or a zipped tape.
  - **Rewind to Start**, **Rewind 30 Seconds** and **Fast Forward 30 Seconds**.
  - **Insert Tape…** (a `WAV` file, or for **CS1** a `ZIP` file with one in it), **Insert Recent** (the last 20 tapes inserted in either deck, without zipped ones for **CS2**, and **Clear Menu**), **Insert Blank Tape…** (creates a new empty `WAV` file), **Eject** and **Show in Finder**.

**Window**
- **TI-99/4A** (`⌘E`): the emulator window.
- **BASIC Explorer** (`⌥⇧⌘B`), **Breakpoints** (`⇧⌘B`), **CPU Explorer** (`⇧⌘E`), **CRU Explorer** (`⌥⇧⌘C`), **Disk Explorer** (`⇧⌘D`), **GPL Explorer** (`⌥⇧⌘E`), **GROM Explorer** (`⌥⇧⌘G`), **Heat Map** (`⇧⌘H`), **MBX Explorer** (`⌥⇧⌘K`), **MBX Keypad** (`⌥⌘K`), **MDOS Explorer** (`⌥⇧⌘D`), **Memory Explorer** (`⌥⇧⌘M`), **Module Explorer** (`⇧⌘M`), **p-Code Explorer** (`⇧⌘P`), **Serial Explorer** (`⌥⇧⌘R`), **Sound Explorer** (`⌥⇧⌘S`), **Speech Explorer** (`⌥⇧⌘P`) and **VDP Explorer** (`⇧⌘V`): see **Explorers** below.
- **Thermal Printer**: the Thermal Printer's paper and where its jobs go (see **Thermal Printer**).

**Emulator window title bar**

The right side of the emulator window's title bar has icons that show what the tape decks, disk drives and TIPI are doing.  Click an icon for a menu.  The icons are only in the emulator window.  The **Disks** and **Tapes** menus have the same controls, except the cassette slider.

- **Cassettes** (CS1 and CS2): green while playing, red while recording, plain when stopped, and dimmed with no tape.  The reels turn while the tape moves.  The menu has the same items as the **Tapes** menu, plus a slider per deck that shows the tape's position.  Drag it to move through the tape; you hear the tape as you go.
- **Disk drives**, the same drives as the **Disks** menu: each drive is green while it reads, red while it writes, plain when idle, and dimmed with no disk.  The menu lists each drive's disk, with **Insert Disk…** (or **Insert Hard Disk…**), **Insert Recent**, **Eject** and **Show in Finder**, and **Show Disk Explorer** at the bottom.  With the IDE card on, its master and slave drives come last.  A CF7+ or nanoPEB's card is after those.
- **TIPI**: shown only while the TIPI is turned on.  The up arrow flashes red as the TI sends to the TIPI, and the down arrow green as it receives.  The icon is dimmed while TiMac isn't connected to the TIPI.  The menu shows the connection state (and why it failed, if it did), the TIPI's address, and **Open TIPI Web Page**.

## Explorers

TiMac has a number of **Explorer** windows that can be opened from the **Window** menu.  These explorers can give you insight into what the computer is doing as it works.  Many of these were designed to help test and debug the emulator itself, but are also quite handy for debugging software running on the emulator.

Note that each open Explorer window consumes processing time from your Mac, so having too many open may cause the emulator to slow down, depending on how powerful your Mac is and what other apps are open on your Mac.

If the Explorer windows are slowing down the emulator, you can adjust their update frequency in the **Emulator** tab in the **Settings** window.

### Hex dumps: Find, Copy and Paste, Undo

The hex and ASCII dumps (Memory Explorer, GROM Explorer, the VDP Explorer's **VRAM** and **Memory** tabs, Module Explorer and the Disk Explorer's sectors) share these commands in the **Edit** menu:
- **Find Hex…** (`⌘F`) and **Find ASCII…** (`⌥⌘F`) open a Find bar above the dump.  Hex and ASCII each remember their own text.  The hex field takes only hex digits, shown in capitals, two per byte, and matches at any byte, even in the middle of a word.  The search covers the whole space, not just the 256 bytes shown: all of CPU, GROM or video memory, the SuperAMS card in the SAMS Page view, the module bank, or the whole disk.  **Find Next** (`⌘G`, or Return in the Find field) and **Find Previous** (`⇧⌘G`) wrap around at the end ("Wrapped to the start." in the Find bar says so), and move the dump to the bytes found.  Find works while the emulator runs.  The Disk Explorer's **Track** tab can be searched too (the raw track or the field shown), but not changed.
- **Replace** replaces the bytes found and finds the next; **Replace All** replaces every match.  The replacement must be the same length as what is found.  Replacing works only while paused.
- Click a byte (or a word, in word views) to select it, and Shift-click to extend the selection, across rows.  **Copy Hex** (`⌘C`) copies the selection as hex (`1F 00 FC`); **Copy ASCII** (`⌥⌘C`) copies it as text, every byte as the character with that code, so even unprintable bytes survive a copy and paste.  **Paste Hex** (`⌘V`) and **Paste ASCII** (`⌥⌘V`) overwrite memory from the start of the selection (they never insert), up to the end of the space, while paused.  Bytes that can't be edited are left as they were.
- **Undo** (`⌘Z`) and **Redo** (`⇧⌘Z`) take back typed edits, pastes and replacements, one window at a time.  Resuming the emulator clears the history, since the program may have changed those bytes since.

In a text field (an address, or the Find field) these keys edit the text as usual, except that Undo first takes back the dump's last change.

The lists can be searched as text, in any case, with **Find…** (`⌘F` or `⌥⌘F`), **Find Next** (`⌘G`) and **Find Previous** (`⇧⌘G`): the disassembly in the Memory, GROM and Module Explorers and the MBX Explorer's **Memory** tab, the Disk Explorer's **Catalog** and **Log**, and the Sound, Speech and MBX Explorers' **Log** (the Speech Explorer's **Vocabulary** has its own Search field).  The line found is selected and scrolled to.  A disassembly search runs on through the whole space (from its start when searching back), and the back arrow returns to where it began.

### Breakpoints

`⇧⌘B` opens this window.  It allows you to set breakpoints for various conditions.  When a condition is met, the emulator pauses the CPU and shows the breakpoint that was triggered.  The **On** checkbox must be checked for a breakpoint to be active.

The top section of the window is a user-defined list of breakpoints that can be added and removed via the `+` and `-` buttons.

Breakpoints, with a few exceptions, support the following attributes:
- **Address**: The starting address for triggering the breakpoint.
- **Label**: The address's label (`LOOP`, or `LOOP+4` for 4 bytes past it) in a program loaded with **Load E/A Program…**.  Type a label to set the address.  See **Labels from your source**.
- **End**: Optional ending address for triggering the breakpoint - if provided, all addresses between **Address** and **End** (including **Address** and **End** themselves) trigger the breakpoint.
- **Value**: Optional value for triggering the breakpoint.  The value read or written must match this value in order to trigger the breakpoint.
- **Mask**: Optional mask to apply to the value.  The mask is `AND`ed with the value being read or written and then is compared to **Value**.  For example, a value of `>80` and a mask of `>80` would match all values from `>80` through `>FF`.
- **Bank**: Optional bank number - only relevant if the address is within a banked memory space.  A cartridge ROM address that's different code in each bank shows a **Label** only with a bank.

The types of breakpoints are:
- **PC at**: When the Program Counter matches the provided address range and optional bank.  Value and mask do not apply.
- **ROM/RAM read byte**: When a memory read matches the provided address range and optional value/mask.
- **RAM write byte**: When a memory write matches the provided address range and optional value/mask.
- **VRAM read**: When a video memory read matches the provided address range and optional value/mask.
- **VRAM write**: When a video memory write matches the provided address range and optional value/mask.  On a V9938, addresses go up to `>2FFFF`, as in the VDP Explorer's **VRAM** tab.  Memory changed by its drawing commands doesn't count; use **V9938 command** for those.
- **GROM/GRAM read**: When a GROM/GRAM memory read matches the provided address range and optional value/mask.
- **GRAM write**: When a GRAM memory write matches the provided address range and optional value/mask.
- **CRU read**: When a CRU read matches the provided address range and optional value/mask.
- **CRU write**: When a CRU write matches the provided address range and optional value/mask.
- **VDP register write**: When a VDP register write matches the provided register range and optional value/mask.  On a V9938 this includes writes through its indirect register port (`>8C06`).
- **V9938 palette write**: When a palette entry in the provided range (`#0`–`#15`) is written through the V9938's palette port (`>8C04`) and its color, three digits `>RGB` of 0–7, matches the optional value/mask.
- **V9938 command**: When the V9938 is given a drawing command in the provided range (`#0`–`#15`, the first digit of register 46: `#0` is STOP, `#12` HMMV, `#13` HMMM, `#15` HMMC).  The message shows the command and its coordinates.  Value and mask do not apply.
- **ROM/RAM read word**: When a memory read matches the provided address range and optional value/mask.
- **RAM write word**: When a memory write matches the provided address range and optional value/mask.
- **Interrupt mask change**: When the interrupt mask changes (and optionally matches the provided value/mask).
- **GPL PC at**: When the GPL interpreter is about to fetch a GPL instruction in the provided GROM address range.  Value, mask and bank do not apply.
- **p-Code PC at**: When the p-System's interpreter is about to fetch a p-code instruction in the provided address range.  **Bank** limits it to the memory the code is in (CPU RAM, VDP RAM, P-Code GROM or console GROM).  The p-System can load a program somewhere else the next time, so set these once it is loaded.
- **MDOS call**: When a task on a Geneve 9640 calls MDOS.  The address is the library's number, then the opcode: `>0701` is Memory: Get pages, and `>0700` to `>07FF` is any call to the memory library.  The Bank column shows the call's name.  The MDOS Explorer's call log can set these.
- **MDOS task switch**: When MDOS gives the CPU to another task.  The address is the task's page, as the MDOS Explorer shows it; `>0000` to `>00FF` is any task.
- **P-Code GROM read**: When a byte is read from the P-Code card's own GROMs.  **GROM/GRAM read** covers only the console's GROM ports.
- **Sound register write**: When a write to the sound chip changes a register in the provided register range (`#0`–`#7`: tone 1–3 periods at 0, 2 and 4, attenuations at 1, 3, 5 and 7, the noise control at 6) and its new value matches the optional value/mask.  A tone period's value is all 10 bits, so it matches once both of its bytes are written.
- **Speech command**: When a command written to the speech synthesizer is in the provided range (`#1` Read Byte, `#3` Read and Branch, `#4` Load Address, `#5` Speak, `#6` Speak External, `#7` Reset) and its value matches the optional value/mask.  The value is the speech ROM address for Speak, the byte read for Read Byte, and the low 4 bits of the command for the others (the address nibble for Load Address).
- **SID register write**: When the SID Master 99 passes a write to its SID in the provided register range (`#0`–`#24`: voice 1 at 0–6, voice 2 at 7–13, voice 3 at 14–20, then the filter and volume) and the byte matches the optional value/mask.  A word written to the card is two writes to the same register, low byte first.
- **FORTi register write**: As **Sound register write**, for a write to any of the FORTi card's chips (`>8402`–`>841E`).
- **MBX PC at**: When the MBX's 6809 is about to run an instruction in the provided address range.  Value and mask do not apply.
- **MBX read** and **MBX write**: When the MBX's 6809 reads or writes a byte that matches the provided address range and optional value/mask.  Fetching instructions does not count as a read.
- **MBX command**: When the TI sends the MBX a command in the provided range (`#1`–`#28`; `docs/mbx.md` lists them).  Value and mask do not apply.
- **BASIC line**: When a running TI BASIC, Extended BASIC or Geneve ABASIC program is about to run the line number in **Address** (decimal).  End, value, mask and bank do not apply.
- **BASIC variable write**: When a running TI BASIC, Extended BASIC or Geneve ABASIC program writes a variable (ABASIC stops after the statement, the others after the line): `X`, `A$`, a whole array `A`, or one element `A(3)`.  The condition is any write (even of the same value), `=`, `<>`, `<`, `<=`, `>` or `>=` a number (`=` and `<>` a text for strings), or a range `low < x < high` where each `<` can be `<=`.  Click the condition to edit it.  The emulator pauses right after the line that wrote the variable, even if it is the last line the program runs.

The bottom section of the window provides breakpoint triggers that can be used to help debug software running on the emulator.  These conditions are typically indications of software bugs.  Note that the console ROMs actually have some bugs that would trigger these breakpoints, but those are explicitly excluded from the breakpoint triggers to avoid false positives.  On a Geneve 9640, those about the TI-99's own memory map, ports and CRU chip are disabled.

Each breakpoint has a **Hits** counter that tracks how many times the breakpoint has been triggered.

There is also a button to export the breakpoints to a file to save for later, and a button to import saved breakpoints (which will overwrite any breakpoints currently defined).

### CPU Explorer

`⇧⌘E` opens this window.  It shows the current state of the CPU.
- **ST**: The **ST**atus register, decoded into its various bits.  This is editable when paused.
- **PC**: The **P**rogram **C**ounter, the address currently being executed.  This is editable when paused.
- **WP**: The **W**orkspace **P**ointer, the address where registers `R0-R15` live.  This is editable when paused.
- **R0-R15**: The values of the 16 workspace registers.  These are editable when paused.
- **VDP Address**: Current address used for reading or writing to VDP memory.  This is editable when paused.
- **GROM Address**: Current address used for reading from GROM memory.  This is editable when paused.
- **Count Cycles**: Counts the CPU cycles from the **From** address until the **To** address is reached, with the last, minimum, maximum and average counts.  The instruction at **From** is counted, the one at **To** isn't.  Use the same address in both to time a loop.  Interrupts that happen on the way are counted too, so **Min** is the time without one.  Changing an address starts over.
- **Record for Step Back**: Keeps what the last million or so instructions changed (a few seconds), so that the **Step Back** button (**Emulator** > **Step Back**, `⌥⌘S`) can undo them one at a time while paused.  Registers, memory, VDP RAM, the VDP's and GROMs' addresses, keyboard and interrupt lines, SuperAMS pages and most cartridges' banks go back.  Sound, speech, cassettes, the timer and the screen's timing don't: a note names the chip that keeps what it was sent.  You can't step back past an instruction that used an expansion card (such as a disk controller), GRAM or the F18A's own registers.  A reset, a saved state or a loaded program empties the record.  It uses 48 MB while it's on.
- **Debug Log**: What the program printed with `>012r`, shown while **Classic99 debug opcodes** is on in the **Emulator** tab of **Settings**.  **Show** opens the whole log.
- On a Geneve 9640 also the TMS9995's decrementer and the interrupts waiting on it.
- **Pause/Resume** button (**Emulator** > **Pause**/**Resume**, `⌘P`): Pauses or resumes CPU execution.  Audio is muted while paused.
- **Single-Step** button (**Emulator** > **Step**, `⌘S`): Enabled when paused.  Executes the next instruction only.
- **Step-Over** button (**Emulator** > **Step Over**, `⇧⌘S`): Enabled when paused at a `BL`, `BLWP`, or `XOP` instruction.  Executes the subroutine and pauses after it returns to the caller.
- **Reset** button (**Emulator** > **Reset Console**, `⌘R`): Resets the console via the unmaskable RESET interrupt.
- **Load Int** button (**Emulator** > **Load Interrupt**): Sends the unmaskable LOAD interrupt to the console.

### Editor/Assembler DEBUG

The Editor/Assembler disk's DEBUG program (the "99/4 DEBUGGER") runs in TiMac.  Load it with Editor/Assembler option 3 (Load and Run), file `DSK1.DEBUG` with Editor/Assembler's Disk A inserted, then press Enter and type the program name `DEBUG`.
- `R` shows and changes WP, PC and ST: type a new value or press Space to keep each one, Enter to finish.
- `B` *address* sets a breakpoint (DEBUG writes an `XOP 1` there).  `E` runs the program until a breakpoint.
- **Emulator** > **Load Interrupt** breaks into DEBUG from a running program.
- To step, turn on **Single-step debugger board** in the **Emulator** tab of **Settings**.  `S` then runs one instruction and shows WP, PC and ST; `S` *count* (for example `S5`) runs that many.  `E` still runs until a breakpoint.  Without the board, `S` runs freely like `E`.

### CRU Explorer

**Window** > **CRU Explorer** (`⌥⇧⌘C`) opens this window.  It shows the CRU (Communications Register Unit), the TI's serial I/O bus: the TMS9901 chip in the console, and the peripheral cards and cartridges that answer CRU bits.  CRU addresses are shown as `R12` values, as in an `SBO`, `SBZ`, `TB`, `LDCR` or `STCR` instruction.
- **9901**: Interrupt or clock mode, the clock register, decrementer and clock read register, whether a timer interrupt is pending, and INTREQ.  For each interrupt INT1–INT15, the line a device drives and whether its mask bit lets it through.  Also the keyboard column selected, the Alpha Lock select line, the cassette motors, audio gate, cassette out and cassette in.  On a Geneve 9640, the joystick selected, the video wait states and the TMS9995's decrementer and interrupts instead, and the **Bits** tab has the TMS9995's flags at `>1EE0`, which also switch the Geneve's memory modes.
- **Bits**: Every bit of the console and of each card or cartridge that answers CRU bits (TIPI, disk controller, SuperAMS, a cartridge that switches banks through the CRU, and the single-step debugger board at `>13C0` while it is on in **Settings** > **Emulator**), 16 to a row.  Each card has a heading with its name, its `R12` address, and whether its ROM is mapped in at `>4000`.  **R** is what the CPU reads: live for the console (reading it here never counts as a keyboard scan), the last value read for cards.  **W** is the last value written.  `·` means the bit hasn't been read or written yet.  Hover over a bit to see what it does: the 9901 pin and its use in the console, or for a card what writing and reading the bit does, where known.  When paused, click a **W** bit to write the other value, as `SBO`/`SBZ` would.
- **Log**: Click **Record** to log each CRU instruction: the PC, the instruction, `R12`, the number of bits, the value and whether it read or wrote.  **Hide console bits** leaves out the 9901 (the keyboard scan alone fills the log), and **R12 from**/**to** keeps only a range.  Set them before recording.  The log keeps the last 10,000 instructions.  **Stop** ends recording, and **Clear** empties the log.

### GPL Explorer

`⌥⇧⌘E` opens this window.  Much of the console's software, including TI BASIC, Extended BASIC and the title screen and menu, is written in GPL (Graphics Programming Language), which the console ROM interprets.  This window shows the state of that interpreter.
- **GPL PC**: The GROM address of the GPL instruction about to be fetched, or the one in progress.  This is editable when paused with **At Fetch** lit.
- **At Fetch**: Lit when the CPU is paused just as the interpreter fetches the next GPL instruction.  When it is not lit, the CPU is in the middle of a GPL instruction, an interrupt, or a program outside the interpreter.
- The previous and current GPL instructions, disassembled, with TI's names once you load a listing of the console's or the cartridge's GROMs (see **Labels from your source**).
- **STATUS**: The GPL status byte, decoded into its **H**, **GT**, **COND**, **CARRY** and **OVF** bits.  This is editable when paused.
- **Status Block**: The interpreter's variables at `>8370`-`>837F`, such as the timer, the key and joystick values, and the stack pointers.  **DATSTK** and **SUBSTK** are editable when paused.
- **Subroutine stack** and **Data stack**: The return addresses pushed by `CALL` and the bytes pushed by `PUSH`, most recent first.
- **Workspace**: The interpreter's registers at `>83E0`.  Registers with a fixed role are underlined; hover over one to see its role.
- **FAC** and **ARG**: The floating point accumulator and argument: their 8 bytes, and the number they hold.  The number is editable when paused.
- **Pause/Resume** button: Pauses or resumes CPU execution.
- **Step** button: Enabled when paused.  Runs until the interpreter fetches the next GPL instruction.
- **Step Over** button: Enabled when paused at a GPL `CALL`.  Runs the subroutine and pauses after it returns.

### MDOS Explorer

Shows the Geneve 9640's operating system, MDOS, at work.  It has been tested with MDOS 6.50, 6.70 and 7.46.

- **Tasks**: each task's page, state and time slices, with the current one marked.  Select one to see its registers, memory map, drives, prompt, path and command line.  While the CPU is paused you can edit them, except the map, the drive and the handles.  Text keeps its length.
- **Memory**: who has each of the 256 physical pages, and how many are free.  Click a page for details, and **Show in Memory Explorer** to see its bytes.
- **Calls**: **Record** logs each system call with its arguments and result.  The newest 500 show while recording, and all of the last 10,000 after **Stop**.  Filter by task or library.  Right-click a call to stop the next time it is made.
- **Files**: the files tasks have open, what each `DSK` drive is mapped to, the hard disks (`HDS1`–`HDS3` on the HFDC, and the SCSI, IDE or Horizon drive `SCSMAP` has set for each `SCS`), the TIPI, the RAM disk and the print spoolers.
- **Step Call**: when paused, runs until a task makes its next system call.
- **Step Over**: when paused at a system call (the **At Call** light is on), runs until it returns to its task, even if other tasks run meanwhile.

### p-Code Explorer

`⇧⌘P` opens this window.  It shows the p-System's interpreter while the P-Code card is on.
- **The top line**: which memory the code is in, with its segment, procedure and offset in the segment.
- **The instructions**: the previous one, the current one in bold, and those that follow it.
- **Step**: when paused, runs until the interpreter fetches the next p-code instruction.
- **Step Over**: when paused at the fetch of a p-code call (the **At Fetch** light is on), runs the procedure and pauses when it returns.  For any other instruction, use **Step**.
- **The interpreter's workspace**: R8 is the p-code PC, R9 the current activation record and R10 the stack pointer.
- **Stack**: the 16 words from the top down.

### MBX Explorer

**Window** > **MBX Explorer** (`⌥⇧⌘K`) shows the inside of the Milton Bradley MBX, a computer of its own with a 6809 CPU.  If the MBX isn't plugged in, the window says what to turn on.
- **The top line**: **Pause**/**Play**, **Step** (one 6809 instruction) and **Step Over** (runs a subroutine until it returns), the 6809's PC, whether the joystick port is connected to the TI, the joystick the TI selects, the speech chip's mode and the self-test's result.  The TI runs along with each step.
- **CPU**: the registers, flags and interrupt lines, the disassembled instructions and the stack.  While paused, you can edit the registers.
- **Speech**: the SP1000 speech chip's control bits, sample rate, timers and parameters, and a scope of its output, or of the microphone while it listens.
- **I/O**: the PIA that carries the link to the TI and the keypad, the joystick inputs, and the keys held.
- **Memory**: the RAM (`>3800`–`>47FF`) and ROM (`>E000`–`>FFFF`), as hex or disassembled.  While paused, you can edit the RAM.
- **Log**: click **Record** to list the commands the TI sends and the MBX's answers, decoded, with their raw bits.  **Ignore Idle Reports** leaves out keypad reports with no key held and joystick reports with nothing pressed or moved, so they don't fill the log.  Turn off **Joystick Reports** to hide the other joystick positions too.

### BASIC Explorer

`⌥⇧⌘B` opens this window.  It shows the TI BASIC, Extended BASIC or Geneve ABASIC program in memory and, while it runs, its state.  It picks whichever BASIC is in use, and says which at the top right (and whether Extended BASIC keeps the program in the 32K expansion).  TI BASIC works on the TI-99/4A, TI-99/4QI and TI-99/4 consoles; Extended BASIC means TI's Extended BASIC 1.0 or 1.1 cartridge, or one made from 1.1 (2.5 to 2.9, RXB, Mechatronic, Triton's Super Extended BASIC and Extended BASIC Plus), with or without the 32K expansion.  On a TI-99/8 it shows the built-in Extended BASIC II.  On a Geneve running MDOS it shows Advanced BASIC (ABASIC; tested with 4.06, 4.08 and 4.09).  With several MDOS tasks it shows the running one if that's ABASIC, otherwise the ABASIC that ran last.
- **Listing**: The program, with the line about to run highlighted.  In ABASIC, the statement being run is marked in the line too.  In Extended BASIC and ABASIC, the main program and each `SUB` get their own section, and the line at the top says which `SUB` is running.  After a **BASIC variable write** breakpoint, the highlighted line is the one that runs next.  Click the circle beside a line number to add or remove a **BASIC line** breakpoint.
- **Variables**: Each variable and its value; arrays expand to their elements.  When paused, a number can be edited (an integer in ABASIC or Extended BASIC II from -32768 to 32767), and a string can be edited if the new text has the same length.  Right-click a variable and choose **Break on Write…** to add a **BASIC variable write** breakpoint.  In Extended BASIC and ABASIC the main program's variables come first, then each `SUB`'s, in listing order; a breakpoint names a variable of the part of the program that is running.  Below the list is the program's `OPTION BASE`, the lowest array index (0 or 1); hover over it for an explanation.
- **Stack**: The value stack, most recent first: `FOR` loops, `GOSUB` returns, Extended BASIC `SUB` calls, and values being evaluated.
- **Pointers**: The interpreter's scratchpad pointers.  The window is tall enough to show them all.
- **Files**: The open files (the PAB list): file number, name, last operation, flags, buffer, record length and record number.
- **Sprites** (Extended BASIC and ABASIC): Each sprite as `CALL SPRITE` gives it: character, color, row, column and velocities.  When paused, each can be edited.  A new color goes to every row of an ABASIC sprite.
- **Links** (Extended BASIC with 32K, but not the TI-99/8's): The `CALL LINK` names `CALL LOAD` put in the DEF table after `CALL INIT`, with their addresses.  ABASIC has them too, with its own routines last.
- **Status** (ABASIC): The lines for `ON ERROR`, `ON BREAK`, `ON KEY` and `ON MOUSE`; memory used and free; the last error and the next `DATA` line; and the text of the function keys.
- **Pause/Resume** button: Pauses or resumes CPU execution.  Enabled only while a program is running (use the **CPU Explorer** otherwise).
- **Step Line** button: Enabled when paused in a running program.  Runs until the program is about to run its next line.
- **Step Over** button: Enabled when paused at the start of a line with a `GOSUB`, or in Extended BASIC and ABASIC a `CALL` of one of the program's `SUB`s.  Runs the subroutine and pauses at the next line.
- **Step Statement** button (ABASIC): Runs to the next statement, so a line with `::` takes several steps.

When no BASIC program is in memory, or the CPU is paused inside a routine that borrows the interpreter's pointers (such as the disk controller), the window says so.

### Disk Explorer

`⇧⌘D` opens this window.  It shows the contents of the inserted floppy or hard disks.  It can show the catalog listing of the drive, the raw sectors, the raw tracks, and a log of the disk controller activity.  It opens on the catalog the first time, and after that on whichever tab you used last.  The contents of the drive can be edited when the emulator is paused, but be careful, because it is easy to corrupt data on the disk by hand-editing it.  Edits to a sector (typing, pasting, replacing) are written to the disk at once; **Edit > Undo** writes back what was there.

**Load into Memory…** loads an E/A option 3 or option 5 file and starts it: see **Editor/Assembler Programs**.

In the catalog listing, individual files can be exported to your computer in TIFILES format.  Exported files get the `.tfi` extension, and the Quick Look extension shows their contents when you select one in the Finder and press the space bar (a TIFILES file with no extension can't be previewed, because the Finder knows a file's type only from its extension).  Quick Look also lists the files in an Archiver archive saved in TIFILES format as `.arc` or `.ark`.  The contents of directories and [Archiver](https://www.arcadeshopper.com/wp/ti-99-4a-faq-archiver/) archives can also be viewed by double-clicking on them.  The content of text files, data files, TI BASIC, Extended BASIC or Geneve ABASIC programs, E/A option 3 or option 5 files, and GIF images stored in DIS/FIX files can be viewed by double-clicking on them.  The viewer can copy the contents, save them as a text file, or save a GIF image as a `.gif` file.

On a UCSD p-System disk, the catalog lists the p-System's own files with their blocks and dates.  **View Contents** shows text files as text, and code files as p-code by segment and procedure.  While the CPU is paused, **Import Files…** (or a drop on the list) adds files: a plain text file (`.txt`, `.pas` or `.text`) becomes a p-System text file named `NAME.TEXT` that the Editor opens, and any other file is copied as it is.  **Rename…** and **Delete…** work as on TI disks; names are upper case, up to 15 characters.  A file goes in the first free space big enough for it: use the Filer's **K(runch** when free space is split up.

When the emulator is paused, the catalog can also change the disk:
- **Import TIFILES…** adds TIFILES files to the disk.  You can also drag them from the Finder onto the catalog.  If a file with that name already exists, TiMac asks whether to replace it, import it under a new name, or skip it.
- **New Directory…** creates a directory (on a hard disk, or on a floppy with the Myarc HFDC).
- **Extract Archive…** (also in an archive's right-click menu) asks for a directory name, creates that directory next to the selected Archiver archive, and writes the archive's files into it.
- **Rename…** and **Delete…** (also in each file's right-click menu; `Delete` deletes the selected file) rename or delete a file or directory.  TiMac asks before deleting.
- **Protect** and **Unprotect** (in a file's right-click menu) set or clear the file's protect flag, shown as `P` in the catalog.

**Show in Finder** shows the selected disk's image file in the Finder, and **Export Disk…** saves a floppy or a RAM disk drive as a `DSK` sector dump, for example to convert an `HFE` image.

RAM disks on memory cards are listed below the drives: under **Horizon RAMdisk**, the drives its ROS 8 has set up with its CFG program, by drive name (`DSK5`, …, or `DSK6 (Phoenix)` on the Phoenix half of a split card); under **Myarc RAM disk**, `RD` once `CALL PART` has made it; under **CorComp Memory Plus**, `DSKR`.  Their catalog and sectors work as for a floppy, including the changes above while paused (except New Directory), and they are read again as the TI writes to them.  They have no tracks or log.

With the IDE card on, its devices are listed under **IDE card**: `IDE1`, `IDE2`, … with their volume names, one per drive or per partition.  Their catalog, sectors and changes while paused work as for a hard disk, and the log shows the ATA commands (**IDE master** or **IDE slave**).  Two more tabs show the card:
- **IDE**: its CRU bits, the SRAM page, whether the SRAM holds a DSR, the interrupt lines and the volumes, and each drive's image and ATA registers (status bits, error, sector count and number, cylinder, device/head, the last command).
- **Clock**: the clock chip, its time, and its registers as the TI would read them.

### GROM Explorer

`⌥⇧⌘G` opens this window.  It shows a 256-byte window of GROM memory.  The data is displayed as side-by-side hex and ASCII, or GPL code disassembly.  The starting address can be edited at any time.  With the Grommy2 fitted, a picker shows `>0000`–`>5FFF` as the console reads it, or any of the board's banks, its GRAM or its recovery GROM, with its mode and banks above.  The arrow buttons move 256 bytes back or forward, staying within the 8K GROM shown.  In disassembly, they continue from the line after the last one shown, and go back to the previous starting address.

### Memory Explorer

`⌥⇧⌘M` opens this window.  It shows a 256-byte window of CPU memory.  The data is displayed as side-by-side hex and ASCII, or TMS9900 code disassembly, with the same arrow buttons (in hex, 256 bytes at a time).  The starting address can be edited at any time.

If the SuperAMS, the Myarc card, the CorComp card, the Foundation card or the Horizon RAMdisk is enabled, a **Source** per card shows the same view by memory page, and shows which pages are currently mapped.  On a Geneve 9640, the source is its 2 MB of physical memory in 8K pages.  Each card with a DSR at >4000 (TIPI, disk controllers, memory cards) is a source too, by CRU base (**DSR >1100 Myarc HFDC**): its ROM banks as pages, then any RAM on the card, whether or not the card is turned on.  The card's RAM can be edited while paused; its ROM can't.  With up to two cards the sources are tabs; with more, a menu.  With the P-Code card on, **P-Code GROM** shows the card's GROMs, and its **Disassembly** is p-code.

### Module Explorer

`⇧⌘M` opens this window.  It shows the details about the currently inserted module.  With the FinalGROM99, it also shows the name of the cartridge chosen from its menu.  It also provides a 256-byte window of the module's contents, displayed as side-by-side hex and ASCII, or disassembly (GPL for GROM banks, TMS9900 for ROM and RAM banks), with the same arrow buttons (in hex, 256 bytes at a time within the bank).  The starting address and bank can be edited at any time.  The contents of the module can be edited when the emulator is paused.  If you make edits to the RAM portion of a battery-backed cartridge, those edits will be preserved.

### Sound Explorer

**Window** > **Sound Explorer** (`⌥⇧⌘S`) shows the TMS9919 sound chip: three tone channels and a noise channel, the SID Master 99's SID, and the FORTi card's four chips.  The values are what the CPU last wrote; the chip plays each write 40 ms later.
- **Channels**: For each tone, its period (hex), frequency and nearest note; for the noise channel, periodic or white noise and its shift rate (6991, 3496 or 1748 Hz, or tone 3's rate).  Then each channel's attenuation (`0` loudest, `F` off, 2 dB a step) and a level bar.  `◀` marks the channel of the latched register.  While paused, type a period or attenuation, or click a noise type or rate, to write it through the chip as a program would.
- **M** and **S** mute or solo a channel in what you hear.  The chip, the scope's channel traces and saved states are unchanged, and they reset when TiMac quits.
- **Scope**: Each channel's output over about 9 ms, starting from a rising edge so a steady tone stands still, and the mix of the channels you hear.  With the SID Master 99 on, a SID row shows the SID's output, centered on zero, from where it rises through zero, and scaled to its peak.  It freezes while paused.
- **SID**: Shown only while the SID Master 99 is on.  The card's SID: whether the card is selected, and for each voice its frequency (hex, Hz and nearest note), pulse width, attack/decay and sustain/release (hover for their times), and control register (waveforms, gate, sync, ring, test).  Then the filter cutoff, resonance and routing, filter mode and volume, and voice 3's oscillator and envelope as the chip reads them back.  **M** and **S** mute or solo a voice: a muted voice's waveform is withheld, so it still drives sync and ring modulation.  While paused, type a value to write it through the card.
- **FORTi**: Shown only while the FORTi card is on.  Each chip's channels (period, frequency, attenuation, `◀` at its latched register), **M** and **S** for each channel, and each channel's output over the same 9 ms as **Scope**.  Chips 1 and 3 are on the left, 2 and 4 on the right.  While paused, type a period or attenuation to write it through that chip.
- **Log**: Click **Record** to log each byte written to the chip (`>8400`), the SID (`>5800`) and the FORTi card's chips (`FORTi 1+3` names the chips a write reached): the time since Record, the PC (**Edit** for a change made in this window), the byte, and what it set, for example `Tone 1 period >1AB (262.0 Hz, C4 +2¢)` or `SID Voice 1 control >41 (pulse, gate)`.  **Channel** shows one channel only, or **SID**.  The log keeps the last 10,000 writes.

### Heat Map

**Window** > **Heat Map** (`⇧⌘H`) shows which bytes the CPU reads (green), writes (red) and executes (blue), recorded while the window is open.  Time is the emulator's: paused, nothing ages.
- **CPU**, **VRAM**, **GROM** and **Banked** tabs.  **Banked** has a picker for each banked memory used so far: SuperAMS, Myarc, CorComp, Foundation and Horizon RAM by physical page, cartridge ROM banks, GROM bases, the P-Code card's GROMs, and each card's DSR space.  On a Geneve 9640, **CPU** counts the addresses programs use, and **Geneve RAM** the 2 MB of physical memory behind them.  Ports (>8400–>9FFF) and card registers aren't memory, so they never show.  VRAM counts the CPU's accesses through the VDP ports, not the VDP's own drawing or a V9938's commands; on a V9938 it covers all 192K.
- **Read**, **Write** and **Execute** turn each kind on or off.  **Count** shows how often a byte was used in the range (**Log scale** keeps one busy loop from hiding the rest); **Recency** shows how recently, fading out over the range.
- **Range** is 1–60 seconds, or **Since reset**.  **Reset** clears everything, running or paused.
- The map on the left is the whole space (for big banked spaces like SuperAMS, only the 4K blocks used so far).  Drag over rows to show them in detail on the right (up to 16K), or click to center on a point.  In the detail, each cell is a byte: hover for its counts, when it was last used and the PC that used it; click to open it in the Memory, VDP, GROM or Module Explorer (cartridge ROM), or the Memory Explorer's card or DSR source for banked spaces.

### Serial Explorer

**Window** > **Serial Explorer** (`⌥⇧⌘R`) shows one port of the RS232/PIO cards, or the Miniwriter III+ cartridge's (**Miniwriter PIO**), at a time; pick it with **Port**.  The top shows what the port is connected to, how many bytes have gone each way, and the format the TI set (for example `9615 7O1`: the TMS9902's nearest rate to 9600, 7 data bits, odd parity, 1 stop bit).  **Connect to** changes the connection (see **RS232/PIO Cards**): choose the kind and its files, device, host or printer, then click **Connect**.  **Disconnect** frees the port; a null modem's other port is freed too.
- **Log**: the last 4,096 bytes, as hex and text.  **TX** is from the TI, **RX** is to the TI.  The TI's RS232 DSR echoes what it receives, so input shows up both ways.  **Pause**, **Clear**, and **Export…** (the last 64K bytes, as text).
- **Terminal**: what the TI sent, as a terminal would show it.  Type a line and press Return to send it to the TI, ending with a carriage return.
- **Registers**: the port's TMS9902 (control, rates, interval, buffers, error flags, RTS/CTS/DSR, interrupts, which register the next CRU write loads) or the PIO's latches and handshake lines.
- **Printer**: the pages of the printer's current job, with **Print Now** and **Discard Job**.

### Speech Explorer

**Window** > **Speech Explorer** (`⌥⇧⌘P`) shows the speech synthesizer: the TMS5200 chip and its 32K speech ROM.  If speech is turned off in **Settings** > **Emulator**, or `ti99_speech.zip` isn't in the ROMs folder, the window says which.
- **Status**: **TS** (talking), **BL** (FIFO at most half full) and **BE** (FIFO empty) are bold when on.  Next come the mode (Idle, Speak, or Speak External), the speech ROM's address counter, and the phrase the last Speak started (for example `TEXAS INSTRUMENTS`), named from the ROM's own word list.  The FIFO row shows the bytes waiting during Speak External, and a command waiting for speech to end.  The Frame row has the energy, pitch and K1–K10 indices the chip is applying.  Hover over an index to see its value.
- **Mute** silences speech in what you hear.  The synthesizer keeps running, and the mute resets when TiMac quits.
- **Scope**: The last half second of speech output, and the energy and pitch of the last 200 frames (5 seconds of speech).  It freezes while paused.
- **Log**: Click **Record** to log each command written to the synthesizer (`>9400`) with its PC.  Examples: `Load Address nibble >A`, `Speak at VSM >351A (HELLO)`, `Read Byte -> >48`.  Speak External data is grouped, up to 16 bytes to an entry.  Each frame the chip reads is logged too, for example `Frame voiced: E 14 P 42 K 18 18 7 …`, along with repeat, silence and stop frames.  Use **All**, **Commands** or **Frames** to choose what's shown.  The log keeps the last 10,000 entries.
- **Vocabulary**: The 373 words and phrases in the speech ROM, with their addresses and lengths, and a search field.  **Speak** says one, using Load Address and Speak as a program would.  It's enabled only while running and the synthesizer is idle.  A program that is using speech at the time may be confused by it.

### VDP Explorer

`⇧⌘V` opens this window.  It shows the current state of the video processor.  It contains several tabs:
- **Registers**: Shows the values of the standard VDP registers `R0-R7` and the status register.  These values are decoded to explain their meanings.  These are editable when paused.  With a V9938, it lists `R#0-R#23` instead, with what each selects.
- **Command**: Shows the V9938's command registers `R#32-R#46`, and the command running and how far it has got.  The registers are editable when paused, but editing them does not start a command.  This tab only appears with a V9938.
- **Enhanced**: Shows the values of the enhanced F18A registers when the F18A has been unlocked.  These are editable when paused.
- **Palette**: Shows the F18A palette, or the 16 entries of the V9938's.  This is editable when paused.
- **Status**: Shows the values of the enhanced F18A status registers when the F18A has been unlocked, or the V9938's status registers `S#0-S#9`.  These values are decoded to explain their meanings.  These are editable when paused.
- **GPU**: Shows the state of the F18A GPU when the F18A has been unlocked.  This shows data similar to the **CPU Explorer**, including buttons to step 1, 10, or 100 instructions forward when paused.  It also shows a disassembled view of the GPU's instructions.
- **Tables**: Shows the Name Table and the Pattern Table with colors.  In the V9938's Graphic 4 to 7 modes, it shows every bitmap page in video RAM instead, including those not on the screen.  Hover over an image for the address and value.
- **Sprites**: Shows the Sprite Attribute and Pattern Tables.  For the V9938's mode 2 sprites, this includes the colors of each row and the EC, CC and IC flags.
- **VRAM**: Shows a 256-byte window of video RAM memory.  The data is displayed as side-by-side hex and ASCII.  The starting address can be edited at any time.  The contents of video RAM memory can be edited when paused.  This tab only appears when the F18A is locked.  When the F18A is unlocked, it is replaced with the **Memory** tab that shows the full F18A memory address space.  With a V9938, it shows all 128K of its video RAM and its 64K of expansion RAM, in 16K pages.
- **Config**: Shows PICO9918 configuration registers when using one of the PICO9918 variants (read-only).

## Launch Options

These options are mainly for debugging TiMac itself, or for driving it from scripts or an AI agent.  Pass them when launching TiMac from Terminal, for example:

```bash
open -a TiMac --args -MCPServer YES -AutomationMenu YES
```

- `-Debug YES`: adds a **Debugging** tab to the **Settings** window (debug logging, written to `~/Library/Logs`), **Debug Output** checkboxes to the CPU and VDP Explorers, and **Slow Opcode Stats** and **Timing Stats** windows to the **Window** menu.
- `-MCPServer YES`: runs an [MCP](https://modelcontextprotocol.io) server at `http://127.0.0.1:9950/mcp` (`-MCPPort` changes the port), so an AI agent can type on the TI, read the screen, read and change memory, insert media, set breakpoints, pause and step, take screenshots, and use the app's windows, menus and alerts.  Only programs on your Mac can connect to it, but any of them can.  See [`docs/mcp.md`](docs/mcp.md).
- `-AutomationMenu YES`: adds an **Automation** menu (a state panel and joystick controls), and makes TiMac open files without asking for confirmation, for automated testing.  See [`docs/automation.md`](docs/automation.md).

# License

Copyright (C) 2026 WebDeck Software.

TiMac is free software: you can redistribute it and/or modify it under the terms of the **GNU General Public License** as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. See [LICENSE.md](LICENSE.md).

TiMac is distributed in the hope that it will be useful, but **WITHOUT ANY WARRANTY**; without even the implied warranty of **MERCHANTABILITY** or **FITNESS FOR A PARTICULAR PURPOSE**.

Some source files carry their own license, as their headers say:

- Files ported from MAME's LGPL code (listed below) remain under the **GNU Lesser General Public License**, version 2.1 or later.
- Files ported from MAME's BSD code remain under the **BSD 3-Clause License**.
- The UberGROM support (`UberGROMBoard.swift`) is derived from code by Tursi (Mike Brent) and is used with permission.

[docs/licensing.md](docs/licensing.md) has the full record of the licensing terms.

# Acknowledgements

TiMac builds on the work of many people and would not be possible without their contributions to the community.  **Thank you to the awesome TI community!**

## MAME

[MAME](https://www.mamedev.org/) is TiMac's behavior reference, and much of its peripheral emulation is ported from MAME's source.

| MAME source | TiMac file | License | Copyright holders |
|---|---|---|---|
| `sn76496.cpp` | `TMS9919Sound.swift` | BSD-3-Clause | Nicola Salmoria |
| `tms5220.cpp`, `tms5110r.hxx` | `TMS5220Speech.swift` | BSD-3-Clause | Frank Palazzolo, Aaron Giles, Jonathan Gevaryahu, Raphael Nabet, Couriersud, Michael Zapf |
| `tms6100.cpp` | `TMS5220Speech.swift` | BSD-3-Clause | hap, Couriersud |
| `cassette.cpp`, `cassimg.cpp`, `wavfile.cpp` | `Cassette.swift` | BSD-3-Clause | Nathan Woods, Miodrag Milanovic |
| `wd_fdc.cpp` | `WDFDC.swift` | BSD-3-Clause | Olivier Galibert |
| `flopimg.cpp` | `FloppyImage.swift` | BSD-3-Clause | Olivier Galibert |
| `floppy.cpp` | `FloppyDrive.swift` | BSD-3-Clause | Nathan Woods, Olivier Galibert, Miodrag Milanovic |
| `hdc92x4.cpp` | `HDC9234.swift` | BSD-3-Clause | Michael Zapf |
| `fdc_pll.cpp` | `HDC9234.swift` | BSD-3-Clause | Olivier Galibert |
| `mm58274c.cpp` | `MM58274C.swift` | BSD-3-Clause | Raphael Nabet |
| `mm58167.cpp` | `MM58167A.swift` | BSD-3-Clause | R. Belmont |
| `at29x.cpp` | `AT29C040A.swift` | BSD-3-Clause | Raphael Nabet, Michael Zapf |
| `hxchfe_dsk.cpp` | `HFEFormat.swift` | BSD-3-Clause | Michael Zapf |
| `chd.h`, `chd.cpp` | `CHDFile.swift` | BSD-3-Clause | Aaron Giles |
| `ti_fdc.cpp` | `TIDiskController.swift` | LGPL-2.1+ | Michael Zapf |
| `cc_fdc.cpp` | `CorCompDiskController.swift` | LGPL-2.1+ | Michael Zapf |
| `myarcfdc.cpp` | `MyarcDiskController.swift` | LGPL-2.1+ | Michael Zapf |
| `bwg.cpp` | `BwGDiskController.swift` | LGPL-2.1+ | Michael Zapf |
| `evpc.cpp` | `EVPCCard.swift` | LGPL-2.1+ | Michael Zapf |
| `ti99_4p.cpp` | `SGCPUBoard.swift` | LGPL-2.1+ | Michael Zapf |
| `ti99_8.cpp`, `998board.cpp` | `TI998Board.swift`, `Hexbus.swift` | LGPL-2.1+ | Michael Zapf |
| `hexbus.cpp` | `Hexbus.swift` | BSD-3-Clause | Michael Zapf |
| `hx5102.cpp`, `tp0370.cpp` | `HX5102.swift` | BSD-3-Clause | Michael Zapf |
| `upd765.cpp` | `I8272A.swift` | BSD-3-Clause | Olivier Galibert |
| `myarcmem.cpp` | `MyarcMemory.swift` | LGPL-2.1+ | Michael Zapf |
| `horizon.cpp` | `HorizonRAMDisk.swift` | LGPL-2.1+ | Michael Zapf |
| `pgram.cpp` | `PGRAMCard.swift` | LGPL-2.1+ | Michael Zapf |
| `hsgpl.cpp` | `HSGPLCard.swift` | LGPL-2.1+ | Raphael Nabet, Michael Zapf |
| `tn_ide.cpp` | `NouspikelIDE.swift` | LGPL-2.1+ | Michael Zapf |
| `scsicard.cpp` | `WHTSCSI.swift` | LGPL-2.1+ | Michael Zapf |
| `bq4847.cpp`, `bq48x2.cpp` | `RTCChips.swift` | BSD-3-Clause | Michael Zapf |
| `rtc65271.cpp` | `RTCChips.swift` | BSD-3-Clause | Raphael Nabet, R. Belmont |
| `atahle.cpp`, `atastorage.cpp` | `ATADrive.swift` | BSD-3-Clause | smf |
| `ncr5380.cpp` | `NCR5380.swift` | BSD-3-Clause | Patrick Mackinlay |
| `hd.cpp`, `cd.cpp` (nscsi) | `SCSIDevices.swift` | BSD-3-Clause | Olivier Galibert |
| `pcode.cpp` | `PCodeCard.swift` | LGPL-2.1+ | Michael Zapf |
| `geneve.cpp`, `genboard.cpp` | `GeneveBoard.swift`, `GeneveKeyboard.swift` | LGPL-2.1+ | Michael Zapf |
| `genkbd.cpp` | `GeneveKeyboard.swift` | BSD-3-Clause | Michael Zapf |
| `v9938.cpp` | `GeneveMouse.swift` | BSD-3-Clause | Aaron Giles, Nathan Woods |
| `colorbus/busmouse.cpp` | `GeneveMouse.swift` | LGPL-2.1+ | Michael Zapf |
| `tms9995.cpp` | `TMS9995.swift` | BSD-3-Clause | Michael Zapf |
| `hfdc.cpp` | `MyarcHFDC.swift` | LGPL-2.1+ | Michael Zapf |
| `ti99_dsk.cpp` | `TI99DiskFormats.swift` | LGPL-2.1+ | Michael Zapf |
| `mfmhd.cpp`, `mfm_hd.cpp` | `MFMHardDisk.swift` | LGPL-2.1+ | Michael Zapf |
| `mecmouse.cpp` | `MechatronicsMouse.swift` | LGPL-2.1+ | Michael Zapf |
| `tipi.cpp` | `TIPIDSR.swift` | LGPL-2.1+ | Michael Zapf |
| `gromport/gkracker.cpp` | `GRAMKracker.swift` | LGPL-2.1+ | Michael Zapf |

TiMac also follows the behavior of MAME's `tms9901.cpp`, `samsmem.cpp`, `gromport/cartridges.cpp`, `ti99_4x.cpp` and `peb/sidmaster.cpp` (Michael Zapf) without porting their code. The Gigacart support follows Jon Guidry's (hexbus) MAME pull request [16092](https://github.com/mamedev/mame/pull/16092), which also credits him with hardware observations and dump validation.

## TI-99/4A hardware and software

- **TMS9918**, **TMS9918A**, **F18A**, **PICO9918**, **PICO9918 PRO**, and **V9938** by Troy Schrapel via the [pico9918-core library](https://github.com/visrealm/pico9918-core).
- **UberGROM** and **Classic99** by Tursi (Mike Brent) ([harmlesslion.com](https://harmlesslion.com/)). `UberGROMBoard.swift` is derived from the UberGROM firmware and Classic99's `ubergrom.cpp`, used with permission. TiMac's support for SuperAMS over 1 MB follows Classic99's.
- **Gigacart** by Tursi, the hardware `GigacartBoard` emulates.
- **FinalGROM 99** by Ralph Benzinger ([github.com/endlos99/finalgrom99](https://github.com/endlos99/finalgrom99)), GPL-3.0-or-later, with the 2.0 beta's prepared-image support and menu from [github.com/hexbus/finalgrom99](https://github.com/hexbus/finalgrom99/tree/beta1), including /4 changes by Jon Guidry and Lee Stewart and QI changes by Jochen Buur. `FinalGROM99Board.swift` ports the cartridge's CPLD and loader, and the bundled `FinalGROM99.rpk` holds its TI programs.
- **Grommy2** by Erik Piehl ([github.com/Speccery/StrangeCart-Doc](https://github.com/Speccery/StrangeCart-Doc/blob/main/grommy2/README.md)). `Grommy2.swift` follows the board's documentation and its config utility's command protocol (`config.gpl`, [github.com/Speccery/1bpp2basic](https://github.com/Speccery/1bpp2basic), GPL-3.0); no code is taken from either, and the firmware isn't bundled.
- **StrangeCart** by Erik Piehl ([github.com/Speccery/StrangeCart-Doc](https://github.com/Speccery/StrangeCart-Doc)). `StrangeCartBoard.swift` follows its wiki, its flash image format (`src/flash_header.h`) and its TI-side Mini Memory sources; no code is taken, and neither the firmware nor flash images are bundled.
- **TePhOS 9t9** by OPA Phoenix Technologies ([tephos.com](https://tephos.com)), the operating system TiMac's Grommy2 support was built to run. It isn't bundled: its license allows use in emulators but not distribution with one.
- **TIPI** by jedimatt42 ([github.com/jedimatt42/tipi](https://github.com/jedimatt42/tipi)). The built-in TIPI bundles its Pi software (GPL-3.0; its TI-99/4A software is under the Unlicense), which credits the Dreamcodex fonts.
- **xdt99** by Ralph Benzinger ([github.com/endlos99/xdt99](https://github.com/endlos99/xdt99)), GPL-3.0, bundled with the built-in TIPI (tag 3.6.5).
- **sundog** by Wladimir J. van der Laan ([github.com/laanwj/sundog](https://github.com/laanwj/sundog)), MIT: used to check the p-code disassembler against TI's manual.
- **TIImageTool** by Michael Zapf ([github.com/mizapf/tiimagetool](https://github.com/mizapf/tiimagetool)). `TIArchive.swift` reads Archiver archives the way TIImageTool does.
- **hqx** by Maxim Stepin, through FFmpeg's `vf_hqx.c`, Copyright (c) 2014 Clément Bœsch, under the ISC license (its text is in `DisplayFilterShaders.swift`): the hq4x display filter.
- **2xSaI** by Derek Liauw Kie Fa, through [RetroArch](https://github.com/libretro/RetroArch)'s `2xsai.c`, GPL-3.0-or-later, Copyright (C) 2010-2014 Hans-Kristian Arntzen, 2011-2017 Daniel De Matteis: the 2xSaI display filter.
- **Scale2x** by Andrea Mazzoleni ([scale2x.it](https://www.scale2x.it)): the Scale4x display filter follows its published rules.

## Libraries

| Library | License | Copyright |
|---|---|---|
| [pico9918-core](https://github.com/visrealm/pico9918) | MIT | Copyright (c) 2021-2026 Troy Schrapel |
| [libresidfp](https://github.com/libsidplayfp/libresidfp) | GPL-2.0-or-later | Copyright 2011-2026 Leandro Nini, 2007-2010 Antti Lankila, 1999-2004 Dag Lem |
| [Sparkle](https://sparkle-project.org) | MIT | Copyright (c) 2006-2013 Andy Matuschak and others |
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

## Classic99

Tursi's Classic99 was the inspiration for the debugger features in TiMac, including breakpoints and the memory heat map.

## AtariAge TI-99/4A Computers Forums

Thank you to the members of the [AtariAge TI-99/4A Computers Forums](https://forums.atariage.com/forum/164-ti-994a-computers/) for their vast wealth of knowledge about all things Texas Instruments and their eagerness in helping others make the most of their TI computers. So many of my questions were answered there as I developed the emulator.

Special shout-outs to folks who answered a lot of my questions, including Tursi, Gary from OPA, wave motion, PeteE, JasonACT, mizapf, and MarkB.

## The TI-99/4A Tech Pages

The [TI-99/4A Tech Pages](https://www.unige.ch/medecine/nouspikel/ti99/titechpages.htm) are a phenomenal source of detailed technical information regarding the TI-99/4A and were considerably referenced to ensure the emulator is faithful to the original hardware.

## CaDD Electronics The Cyc

[The Cyc](https://caddelectronics.com/the-cyc/) is the most comprehensive collection of TI documentation and software, all fully licensed. Definitely worth the cost if you want to learn everything about Texas Instruments and the TI-99/4A ecosystem.

## Arcade Shopper

The Arcade Shopper [blog](https://www.arcadeshopper.com/wp/category/tiblog/) and [store](https://www.arcadeshopper.com/wp/store/#!/Texas-Instruments-&-compatibles/c/100859029) are a great place to purchase add-ons for your TI hardware, both original and homebrew.

## Western Horizon Technologies TI-99/4A and Geneve Archive

[WHTech](https://ftp.whtech.com) is the definitive repository for all things related to the TI-99/4A and the Geneve 9640.

# History

The TI-99/4A was my first computer and was my 8th-grade graduation gift from my parents.  For the year prior to receiving it, I learned how to code in BASIC using paper and pencil, and then spent my weekends at my local K-Mart where the TI sales rep kindly let me type in my programs and save them to cassette tape when nobody else was around.  My TI, expanded and eventually upgraded to a Geneve 9640, was my main computer up until college, and was my main source of income in high school.

Over 30 years ago, I attempted to write an emulator to run on a PowerPC Macintosh.  I got the emulation of the TMS9900 close to working, but there were bugs I couldn't figure out, and the performance was just too slow.  Eventually, it got shelved.

Fast-forward to 2024, and I decided to take a look at that code and reimplement it using Swift and SwiftUI.  With the help of the TI community, I finally found and fixed the [bug in my original emulator](https://forums.atariage.com/topic/360883-29-year-old-bug/).

Progress came in fits and starts, getting the CPU, VDP, CRU, sound, cartridges, memory map, and TIPI support implemented and working, and then I hit a wall due to lack of time to really dive in to learn speech or disk support.

Fast-forward to the present.  After seeing the wild success people were having using Claude AI to create TI software, I decided to enlist its support in fleshing out the remaining functionality.  It is impressive how it has accelerated my development on this project.

# License texts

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

The complete source code of TiMac, including the LGPL files, is at [https://github.com/webdeck/TiMac](https://github.com/webdeck/TiMac).
