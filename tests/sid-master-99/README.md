# SID Master 99 test

The SID Master 99 card: register writes, CRU deselect around disk access, the Sound Explorer's SID tab, the MCP `sound` tool, the SID register breakpoint, saved states and Settings (`docs/sid-master-99.md`).

Last run: 2026-12-18, passed (audio not checked by ear).

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES -SIDMaster99Enabled YES`; `open -g -a <built TiMac.app>` the `disks`, `carts` and `FinalGROM99` folders once.
2. `sound` `set` with `chip` `sid`: register 24 `0F`, register 15 `10`, register 20 `F0`, register 18 `21`. `sound` shows `SID voice 3: 240.5 Hz (B3 -45¢) … saw, gate`, and its readback has envelope `>FF` with the oscillator moving: the chip is clocked.
3. Cartridges > Reset FinalGROM99 (or insert it), `type` ` 2{READY}`, `F{READY}` (MUSIC), `sound` `record`, then `G` (the first HUBBARD-8). The screen shows `COMMANDO BY ROB HUBBARD … SID MASTER 99`; `sound` shows the voices changing; `log` shows each write twice (`PC >836C`, `MOV R2,@>5800(R4)` writes the byte in both halves of a word). By ear: Commando plays.
4. `pause`, `save_state` `sid-test`, `reset`, `load_state` `sid-test.tistate`: `sound` shows the same SID registers and readback as before the save. `resume` plays on. Delete the file.
5. `breakpoints` `set` `{"breakpoints":[{"kind":24,"address":4}]}`: hits within a second, "Wrote >41 to SID register 4 (Voice 1 control) by >836C MOV R2,@>5800(R4)". Clear with `{}`; `resume`.
6. `remove_cartridge`, `open` `editor_assembler.rpk` and `SID Master 99/sidplayer.dsk`, `reset`, `type` ` {READY}2{READY}5{READY}DSK1.SIDPLAYER1` and Enter. SID PLAY:99 v2.0 loads. Any key, `DSK1.` and Enter lists 12 tunes; space selects 76TROMBON, `P` plays it: "76 TROMBONES - MEREDITH WILSON", `sound` shows `selected` and the voices moving. Loading the tune went through the disk DSR (CRU >1100), which deselected and reset the SID until the next 9901 access.
7. `open_window` `soundExplorer` `tab` `SID`: three voice rows, filter, volume and voice 3 readback; all columns fit the window. Click voice 2's **M**: `sound` shows `muted`; click again. `pause`: the rows stay where they were while running, and the fields become editable.
8. Settings > Emulator: click **8580**: `sound` shows `SID Master 99: 8580` and the tune plays on. Click **6581** again.
9. Relaunch without `-SIDMaster99Enabled`: `sound` ends with `SID Master 99: off`. Tick **SID Master 99** in Settings: `sound` shows it on and selected. Untick it: off again.
