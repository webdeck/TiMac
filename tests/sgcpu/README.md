# SGCPU (TI-99/4P)

`docs/console-vdp.md`. Launch with `-MCPServer YES -AutomationMenu YES`, with `ti99_4p.zip`, `ti99_4ev.zip` and `ti99_evpc.zip` in the ROMs folder.

1. HSGPL flash erased (`gromcards` `load` of 512K of >FF into `u1_grom` and `u4_grom`, on another TI-99). Settings > Emulator > Console: SGCPU (TI-99/4P). Expected: the title screen with `EVPC DIP-SW`; `gromcards` `state` shows 146,320 bytes used in both chips; TI BASIC runs.
2. `cru`: SGCPU at >0F00, EVPC >1400, HSGPL >1B00, SuperAMS 1 MB. Opening a cartridge is refused. Settings > Cartridges and Memory are disabled, with the reason.
3. `probe.a99` (`xas99.py -R`, then `load_object` with `start` `START`), its results at >B100. Expected, as in MAME: `1111 2222 3333 4444 FFFF 0002 D208 0002 C68C 0004 D208 FFFF 0000 AA03 416C AA03 5AA5 1234` (MAME has >00FF for the 13th, nothing being there).
4. Cycles (`cycles`) between its marks T0-T4: 100010, 100010, 84046, 92010, as in MAME. After `CALL MEM8` all are slower (180022, 156022, 148086, 156022), as the code is in RAM; `CALL MEM16` puts them back. Run it again after quitting and relaunching.
5. Save a state, change to the TI-99/4A, load the state. Expected: the SGCPU and the BASIC program return.

MAME: fill its HSGPL's `u1_grom` and `u4_grom` nvram files (two zero bytes, then 512K) with the same GROMs in every 64K bank, then `mame ti99_4p -peb:slot2 evpc -peb:slot3 hsgpl -autoboot_script mame.lua`, with `probe.bin` from `xas99.py -R -b`.

Last run: 2026-12-24, passed.
