# Grommy2 and TePhOS 9t9 test

The emulated grommy2 runs the stock GROMs, the grommy2 config utility and the real TePhOS installer, and TePhOS boots from flash. See `docs/grommy2.md`. You supply the TePhOS release zip (tephos.com); none of it may be committed.

Last run: 2026-12-18. steps 1–11 passed (TePhOS flashed from a stock bank 0).

## Setup

- `library/FinalGROM99/TOOLS/TEPHOS/`: the release's `FinalGrom99/TEPHOS9T9-8.bin` and `TEPHOS9T9-G.bin`. They load under their own names (the FinalGROM99 takes image types from Mac names).
- `library/disks/TOOLS/SYSTEM/TEPHOSV181.dsk` from `Diskettes/`.
- A fresh flash (no `Application Support/Grommy2/flash.bin`), or press Restore Stock GROMs to Bank 0 (banks 1–3 keep what they had).
- Memory expansion 32k or SuperAMS.

## Steps

1. Launch with `-MCPServer YES -AutomationMenu YES`. Settings > Emulator: Grommy2 → On (Firmware 0.7.91). `grommy2` → `Mode 1 (grommy2 banking), bank 0`. The title screen and menu appear as usual.
2. `grommy2 record`. Cartridges > Insert FinalGROM99, `type` ` {READY}2{READY}`, choose TOOLS, then the TEPHOS folder, then GROMMY2 CONFIG. It shows `VER 0.7.91 BANK 0 SHADOW 0 MODE 1` (use `wait_for_text` on `VER 0.7.91`: the line starts as a `VER 0.0.00` template).
3. Press `A` (copy bank 0 to GRAM), then `4` (read GRAM): `BANK 4`, the program keeps running. `0` back to bank 0. `P` shows the banking modes with `1*`. `grommy2 log` lists version, copy, select bank, all `ok`.
4. `open` `TEPHOSV181.dsk`. Reset FinalGROM99, choose 9T9 TEPHOS UPGRADER, press a key at the logo. Expect `Current: HOME COMPUTER >0B5BC3`, `Upgrade: V1.81.2506.02 >0AAE9E`, `Grommy2: V00.07.5B Y1808.0F`. Enter (accessory device DSK1), then `YES{ENTER}`. `grommy2 log`: for banks 0–3 select bank, shadow 1, program flash `>3F`, shadow 0; then banking mode 0.
5. Quit, relaunch, `remove_cartridge`: the title reads TEXAS PHOENIX O/S V1.81.2506.02 (the flash persisted). A key opens the Micro-Manager.
6. Tick A12/A13 wires, Emulator > Reset: the Micro-Manager lists 9T9BASIC, 9T9EDITASSEMBLER, 9T9WRITER. `grommy2` still shows mode 0 (reset keeps the board's state).
7. GROM Explorer: the picker's Failsafe view shows `AA 02` at >0000 (stock GROM 0), banks 0–3 TePhOS. Tick /FAILSAFE, `grommy2 power_cycle`: stock title, `Mode 3 (failsafe)`. Untick, power cycle: TePhOS again.
8. Pause, `save_state`, then (still paused, since TePhOS sets mode 0 within 20 ms of booting) `grommy2 power_cycle` (now mode 1), `load_state`: `grommy2` shows mode 0 again and TePhOS's menu returns.
9. Tick /BANK1. `pause`, then `grommy2 power_cycle` (paused, because TePhOS sets mode 0 within 20 ms of booting): `Mode 1 (grommy2 banking), bank 1, pages 3, 4, 5`. Resume, untick /BANK1.
10. Settings: Grommy2 → On (Firmware 1.0.20) (no reset). From TePhOS's Micro-Manager, start GROMMY2 CONFIG (the FinalGROM99 still holds it): `VER 1.0.20`.
11. In CONFIG press `P` (paging), `2` (mode 2), then `6`, `0C`, Enter (page #2 = the failsafe page). `grommy2 log`: banking mode >02, set pages >00 >01 >0C. `grommy2`: `Mode 2 (8K paging), pages 0, 1, failsafe`; `peek` GROM >4000 shows `AA 02`. Press `0` (mode 0) and set Grommy2 back to On (Firmware 0.7.91).

Not covered: commands 05, 08, 0C (no program found that sends them).
