# FORTi sound card

Checks the FORTi card's decoding, stereo chips, Sound Explorer tab, breakpoint, MCP tool and saved states. Needs `CHARIOTS.dsk` (a TI Forth FORTi music disk) in `library/disks/` and `editor_assembler.rpk` in `library/carts/`.

## Setup

1. Launch with `-MCPServer YES -AutomationMenu YES`; `open -g -a <app> library/disks`.
2. Settings > TIPI: turn the TIPI off (or set it above >1100). With it at >1000 its DSR answers TI Forth's level-2 sector reads with "no drive mapped", and Forth boots to a `?` with `BLOAD` undefined.
3. `sound` `forti` `enabled: true`: the reply lists four chips, all off.

## Steps

1. `open` `editor_assembler.rpk`, then `CHARIOTS.dsk` (DSK1).
2. `type` ` ` and `wait_for_text` `EDITOR`; `type` `2{READY}3{READY}DSK1.FORTH{ENTER}{WAIT 12000}`. The screen shows the Forth menu (DEMONSTRATION 82 LOAD … TO PLAY, ENTER 'PLAY', TI FORTH), as in MAME.
3. `sound` `record`; `type` `59 BLOAD{ENTER}{READY}` (`59 BLOAD  ok`), then `PLAY{ENTER}` with `turbo: false`.
4. `sound` `state`: all four chips show changing tones with scope peaks above 0. `sound` `log`: console entries each followed by `FORTi 1+2+3 …` or `FORTi 2+3+4 …` entries (parallel writes).
5. Listen: the music is in stereo (chips 1+3 left, 2+4 right).
6. `open_window` `soundExplorer` `FORTi`: 16 rows (scroll for chip 4) with moving scope traces. Pause: the period and attenuation fields become editable and the rows keep their size. Type `01FE` into chip 1 Tone 1's period and press Return: `sound` `state` shows chip 1 Tone 1 `>1FE (219.3 Hz, A3 -5¢)`. Click chip 2 Tone 1's **M**: `state` shows it `muted`; click again.
7. `breakpoints` `set` `{"breakpoints":[{"kind":25,"address":1}]}`, `resume`: it stops with `Wrote >… to FORTi register 1 (tone 1 attenuation)`. Clear it.
8. Paused: `save_state`, `sound` `set` `chip: forti`, `forti_chip: 4`, `register: 0`, `value: 123`, `load_state`: chip 4 Tone 1 is back to its saved period.
9. Settings > Emulator: untick **FORTi Sound Card**: `sound` `forti` says `off`, the FORTi tab disappears, the console chip keeps playing its mirrored part. Tick it again: the four chips start silent.

## Notes

`FORTHDEMO.dsk` (`6 LOAD`, `BPLAY`) plays only the console chip at >8400, so it checks that the card leaves ordinary sound alone.

Run 2026-12-18 (TiMac Test build, MCP tools): setup and steps 1–9 passed; step 5's stereo (by ear) not checked.
