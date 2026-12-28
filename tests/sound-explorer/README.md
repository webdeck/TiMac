# Sound Explorer test

Window > Sound Explorer, the MCP `sound` tool and the sound register breakpoint (`docs/audio.md`, **Sound Explorer**; `docs/breakpoints.md`).

Last run: 2026-12-18. steps 2–10 passed; the sound itself not checked by ear.

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES`; `open -g -a <built TiMac.app> library/carts` once.
2. `open` `extended_basic.rpk`, then `type` ` 2{READY}10 CALL SOUND(-4000,440,0,660,10,-5,4){ENTER}20 GOTO 10{ENTER}RUN{ENTER}`.
3. `sound`: tone 1 `>0FE (440.4 Hz, A4 +2¢)` at 0 dB, tone 2 `>0A9 (661.9 Hz, E5 +7¢)` at -10 dB, noise `>4 (white, 6991 Hz)` at -4 dB; scope peaks 1.00, 0.32, 0.00 and 0.63.
4. `open_window` `soundExplorer`. Level bars match. The Scope tab shows 4 cycles of tone 1 and 6 of tone 2, standing still, white noise and the mix. The columns don't shift as the latch marker (`◀`) moves.
5. Click tone 1's **M**: `sound` shows `muted`; the tone 1 trace still moves; the audio loses the 440 Hz tone (by ear). Click it again.
6. FCTN-4 to break, then `sound` `record`, `type` `CALL SOUND(100,262,0){ENTER}{READY}`, then `sound` `log`: `>8B` and `>1A` (`Tone 1 period >1AB (262.0 Hz, C4 +2¢)`, PC >025C), then the attenuations, and the turn-off writes from the ISR at >0A32 100 ms later.
7. `sound` `set` register 2 value `0FE`: the log shows two `edit` entries ending in `Tone 2 period >0FE`.
8. `breakpoints` `set` `{"breakpoints":[{"kind":14,"address":0,"value":427}]}`, then `CALL SOUND(100,440,0)` and `CALL SOUND(100,262,0)`: one hit, "Wrote >1AB to sound register 0 (tone 1 period) by >025C MOVB R2,*R3+". Clear with `breakpoints` `set` `{}`.
9. Paused: the period and attenuation fields become editable. Type `0123` into tone 3's period and press Return, then click **White** (if the noise is already white, click **Periodic** first, or White changes nothing). `sound` shows tone 3 `>123 (384.4 Hz, G4 -34¢)` and noise `>5 (white, 3496 Hz)`. Opening the window and leaving a field without typing writes nothing.
10. `sound` `set` register 4 to `123`, `save_state`, set it to `001`, `load_state`: `sound` shows tone 3 `>123` again.
