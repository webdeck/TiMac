# IR handsets (TI-99/4)

Last run: 2026-12-24, passed; steps 1 to 7 again on 2026-12-27, after the 9901 change that made output pins read back. MAME 0.289 can't be the reference: its handset never finishes the console's handshake (`docs/input.md`).

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, Settings > Emulator > Console TI-99/4, no cartridge, `handsets` `set` `connected` true.

1. At the title screen read >8379 twice, a second apart. Expected: it grows by 60.
2. `hold` SET on handset 1, release; at the menu CLR. Expected: the menu, then TI BASIC. (A tap before the screen starts scanning is missed, as on the console's keyboard.)
3. Tap every key of handset 1, then 2 (YES last). Expected: `1Q 2WAZ3ESX4RDC5TFV6YG7UHN8IJM9OK.0PL` (SET is the space, then G), then YES enters the line. NEXT with CLR, 7, 8 types `!@#`.
4. Run a loop printing `CALL KEY` and `CALL JOYST` of units 1 and 2, then 3 and 4; `hold` joysticks at several places. Expected: the same X and Y, -7 to 7; key 7 of handset 1 gives 7.
5. `joystick` Left and Up. Expected: -7, 7 for unit 1. By hand (2026-12-25, `main`): a controller's left thumbstick, pushed slowly, climbs in steps to 7 each way and returns to 0.
6. Save the state, disconnect, load it. Expected: connected again, the program goes on.
7. Hold NEXT and GO on handset 1. Expected: the title screen.
8. Type on the Mac keyboard, with Shift; then turn off the setting's check box. Expected: the same letters both ways, the second time with no key on the handsets. Shifted keys can differ: a handset types the TI key's own symbol, the Mac's keyboard the one on the Mac's key (⇧6 is `'` and then `^`).
