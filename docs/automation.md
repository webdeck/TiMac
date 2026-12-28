# Automation launch flag

The computer-use background tools (`app_click` and friends) refuse any control that opens a menu (pop-up pickers, context menus), since opening one brings the app to the front. Launching with the `AutomationMenu` argument works around that, for this run only:

```bash
open -g -a <built TiMac.app> --args -AutomationMenu YES
```

`Automation.isEnabled` (`Views/AutomationCommands.swift`) reads it from `UserDefaults` (launch arguments land in its argument domain). Without the flag nothing changes.

## What it changes

- **Settings pickers** (Console, Memory Expansion, TIPI CRU Address, VDP, Refresh rate) use `.automationPickerStyle()`: a radio group under the flag, so `app_click` presses a choice. The Settings window drops its fixed 400 pt height to fit them.
- **Confirmations are skipped**: resets, module inserts, console/memory/VDP/disk controller/TIPI CRU changes, and inserting a disk the TI Disk Controller can't read go ahead as if confirmed. An opened disk image goes in the first empty drive (DSK1 or WDS1 when all are full) instead of asking. Disk Explorer's Delete… still asks.
- **Alerts that only inform** (load and disk errors, Disk Explorer problems, the Settings folder error) don't open: `Automation.show` writes them to stderr as `Automation: …` and to the State panel's Last message line. Questions still ask (Disk Explorer's import name and rename prompts, and Delete…); confirmations are skipped as above. The FinalGROM 99 and TIPI folder errors are SwiftUI alerts and still show.
- **Open and Save panels** don't open: `Automation.run(panel)` picks the State panel's **File names** (comma-separated) inside the automation folder, or a Save panel's default name (`Untitled.dsk`) when the field is empty, or the folder itself for a folder chooser (ROM, FinalGROM 99, TIPI). Set the folder with `open -g -a <app> <folder>`: opening it grants the sandbox read-write access to it, which a typed path wouldn't have. Accessory controls keep their defaults (a 360 KB floppy, the ST-225 hard disk). Tested: New Floppy Image… (`Untitled.dsk`, then `named.dsk`), New Hard Disk Image… (`Untitled.chd`), the ROM folder (a folder without ROMs reports the error; `library/roms/` resets with it), the FinalGROM 99 and TIPI folders (re-picked; the TIPI restarted and reconnected), Save State… and Restore State… (`docs/save-state.md`; Restore skips its confirmation), Breakpoints Export… (`Breakpoints.json`) and Import… (`Breakpoints.json`, and a malformed file), and Disk Explorer export (`ARC3`, `BLOCKEM`) and import (`BLOCK'EM` into another disk; a full disk reports "doesn't have room"). Import needs the CPU paused. An opened disk goes in the first empty drive, else DSK1, so opening several when all are full replaces DSK1 each time. An opened `.wav` goes in CS1, or CS2 when CS1 has a tape; Insert Blank Tape… saves `Untitled.wav` when File names is empty.
- **Breakpoints Type**: a button that steps to the next `BreakpointKind` on each click, instead of the pop-up.
- **Automation menu** (use `app_menu`):
  - **Show State**: a floating panel (an `NSPanel`, kept out of the Window menu) refreshed twice a second: running/idle/turbo/pasting, PC/WP/ST, R0–R15, the VDP interrupt counter at >8379, VDP chip, status and registers 0–7, 32 bytes from a watch address (a text field; `app_type` into it in hex), held joystick directions, both cassette decks (tape, state, position), and keyboard scans per second (steady at a prompt waiting for keys, 0 while the TI is busy; `{READY}` in `app_type` waits for the same thing), the automation folder, the last message, and a File names field for Open/Save. Read it with `app_screenshot`. Both text fields are `AccessibleTextField`s: background `app_type` sets their value through accessibility, which a SwiftUI `TextField` shows but never passes to its binding. To change text already there, use `app_type` with `overwrite_existing: true` (not `mode: "replace"`, which the tool refuses here). It replaces most temporary `onAppear` hooks that printed state.
  - **Joystick 1/2 > Hold/Release Fire, Left, Right, Down, Up**, and **Release Joysticks**: `GameControllerJoysticks` ORs these into the joystick rows like a controller, so a direction or fire stays down until released. Tested with `CALL JOYST(1,X,Y)` (-4 and 4).

**Hex fields** (the CPU, GPL and VDP Explorers' values, `HexField`) are a `CommitTextField` in this mode (as are the GPL Explorer's FAC and ARG numbers), and the memory views' hex rows (`HexRowTextField`) take the same handling: background `app_type` with `overwrite_existing: true` applies the value at once, as Return would. The tool focuses the field, then sets its selected text (AXSelectedText); AppKit puts that text in the field editor only after the call returns, so the field builds the result from the field editor's selection (`NSTextField.replacingSelection`), ends the edit on the next run-loop pass, and applies it. Tested: the GPL Explorer's GPL PC, STATUS, DATSTK, SUBSTK, FAC and ARG, and a Memory Explorer row.

The Disk Explorer catalog's context-menu actions already have buttons under the table; directories open with a double-click (`app_click` with `count: 2`, untested).

Holding a TI key (not a joystick) is `{HOLD X}` in `app_type`; see `docs/input.md`.

Anything else the tools can't reach: the clipboard (use `app_type` on the keyboard text input; see `docs/input.md`), drag and drop from Finder (use `open -a`), and the mechatronics mouse (untested).
