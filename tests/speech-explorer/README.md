# Speech Explorer test

Window > Speech Explorer, the MCP `speech` tool and the speech command breakpoint (`docs/audio.md`, **Speech Explorer**; `docs/breakpoints.md`). Needs speech on in Settings > Emulator and `ti99_speech.zip` in the ROMs folder.

Last run: 2026-12-05: steps 1-8 passed; 9 (mute, by ear) and 10 not yet run.

## Steps

1. Build the `TiMac` scheme and launch it with `-MCPServer YES -AutomationMenu YES`; `open -g -a <built TiMac.app> carts` once.
2. `open` `extended_basic.rpk`, `type` ` 2{READY}`. `speech` `words` with `filter` `HELLO`: `1 of 373 words`, `>351A  87 HELLO`.
3. `speech` `record`, `type` `CALL SAY("HELLO"){ENTER}`, then `speech`: `Talk Status 1 … Speak`, `last Speak at >351A (HELLO)`. After `{READY}`, `Idle`.
4. `speech` `log`: XB's Read Byte walk of the word tree, the five Load Address nibbles A 1 5 3 0, `Speak at VSM >351A (HELLO)` (PC >025C), then frames about 25 ms apart: silence, unvoiced, voiced, repeat, ending in `Frame stop`.
5. `breakpoints` `set` `{"breakpoints":[{"kind":15,"address":5,"value":13594}]}`, then `CALL SAY("YES")` and `CALL SAY("HELLO")`: one hit, "Speak at VSM >351A (HELLO) by >025C MOVB R2,*R3+". Clear it, `resume`.
6. `open_window` `speechExplorer`, then run `10 CALL SAY("#TEXAS INSTRUMENTS#")` / `20 GOTO 10`. The strip shows TS bold, Speak, the phrase `TEXAS INSTRUMENTS`; the Scope tab shows the waveform and energy/pitch history; the columns don't shift. `speech` state's scope peak is about 0.9. The loop doesn't scan the keyboard: `reset` to stop it.
7. Vocabulary tab: 373 words. Search `HELLO`; **Speak** is enabled while idle. Clicking it says HELLO, the strip goes to Speak, and the message reads `Speaking HELLO (VSM >351A)`; the button is disabled while talking.
8. `type` `CALL SPGET("HELLO",A$)::CALL SAY(,A$){ENTER}{READY}` while recording: `Speak External (>60)`, `Speak External data, 16 bytes: …`, then 8-byte groups between frames that match step 4's.
9. **Mute** on: speech is silent (by ear) while TS, frames and the log keep going. Off again.
10. Settings > Emulator, speech off: the window says to turn it on. On again.
