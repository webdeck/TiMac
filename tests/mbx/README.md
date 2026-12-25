# MBX

Checks the Milton Bradley MBX (`docs/mbx.md`): the link to the TI, keypad, joysticks, speech, recognition and saved state.

## Setup

1. Put `mbx_MM52664MBX-N_ROM.bin` in the ROMs folder.
2. Launch with `-MCPServer YES -AutomationMenu YES` and open the cartridge folder. Use full MBX cartridges (16K ROM, `mbx` board with RAM).
3. `mbx` `{"action": "set", "enabled": true, "microphone": false}`. With the microphone on, `say` loses most of each word. Turn it back on afterwards if it was on.

## Steps and expected results

1. `mbx` `state`: plugged in, self-test errors >00, and a loudest output of about 40 (it said READY).
2. Quit and launch again: still plugged in.
3. `mbx_championship_baseball.rpk`, any key, `2`, then `type` `AL{ENTER}` and `BO{ENTER}`. At RECORD VOICE COMMANDS, press **Yes** once (`mbx` `{"action":"press","key":"Yes"}`, or the MBX Keypad window): the game goes on to the recording prompt.
4. At each PLEASE SAY, `mbx` `say` the word shown (`{"action":"say","text":"PITCHER"}`: the argument is `text`; any other name says nothing, so the game waits). Nine words, twice, for AL; then YES and the same for BO (GO skips training for both). Every word is accepted, then the game starts.
5. With BO in the field, `say` each word and `peek` >388B (`mbx` `peek`): 1 pitcher, 2 first, 3 second, 4 third, 5 home, 6 shortstop, 7 left, 8 centerfield, 9 right. An untrained word gives a much larger distance at >3887.
6. `pause`, `save_state`, quit, launch, `mbx` `set` `enabled` false, `load_state`, `resume`: the MBX is plugged in again and still recognizes the words.
7. `mb_superfly.rpk` (from the original dump: its title follows the first key, without the TI menu, and is drawn right with the MBX in): type a name, then GO. About 6 seconds later: `joystick` moves the fly the way it's held; `stick` `knob` 0.25, 0.5, 0.75 and 1 face it left, up, right and down, and so does pointing a game controller's right thumbstick those ways, half or fully pushed (it stays when released); after button 1 a shot goes about 40 pixels and after button 3 over 100; button 2 sprays.
8. `set` `enabled` false, Extended BASIC, `CALL JOYST(1,X,Y)`: ordinary joysticks read 4 4 for right and up, -4 0 for left.
9. Settings > Joysticks > Joystick Port (`open_window` `settings` tab `Joysticks`, then `ui` `set` on the pop-up, or `press` each radio button with `-AutomationMenu`) switches between Joysticks, Mechatronics Mouse and MBX.
10. MBX Keypad > **Choose Overlay…**: a scan of an overlay lines up with the keys.
11. At Baseball's ENTER YOUR NAME, press keys by time, as real keys are (`type` with `key_ms` 100; plain `type` pastes, which skips the joystick key rule): `MIKEY{ENTER}SDXJQ`. Every letter appears (checked 2026-12-18 with `key_ms`). In Superfly, the right arrow and E still move the fly right and up.
12. In a Baseball game, open `mb_superfly.rpk` and press a key: its title appears. The cutoff only sometimes lands inside a byte, so also: `pause` while `mbx` `state` shows the 6809 PC at >E299 to >E373, `save_state`, then `load_state`, `resume`, `open` a cartridge: the PC leaves that range.
13. After step 4, `reset`, start Baseball again with the same names and press GO instead of YES for both: step 5's words are still recognized.
14. `mousetest.rpk`, then Settings > Joysticks > Joystick Port: Mechatronics Mouse. The MBX is unplugged, a click on the screen captures the pointer, and moving the mouse changes the X and Y totals (half a count per point, right and down positive); the left button turns the lower two values from >001F to >001E, the right to >000F. Escape releases the pointer.

Tested 2026-12-16: all steps; in step 5, 20 of 21 trained words matched. The Mac's microphone was checked by hand in Baseball. The game controller's right thumbstick was checked by hand in Superfly. Step 14's exact motion and buttons were fed in through a temporary hook.

Rerun 2026-12-16 with the MBX Explorer added: steps 1 and 3 to 5, with the microphone off. 36 of 36 words were accepted the first time and 18 of 18 recognized.

Run 2026-12-18 (TiMac Test build, MCP tools): steps 1–6, 8, 9, 12's first part and 13 passed. Step 4: 36 of 36 words accepted. Step 5: 8 of 9 right the first time (FIRST read as 4, right on a retry); untrained words gave distance 6 against 1–4 for trained ones ("much larger" is only somewhat larger). Step 7: Superfly stayed at PRESS ANY TI KEY (not resolved). Step 12's PC range wasn't caught in 60 tries. Steps 10 and 14 are by hand.

Microphone, 2026-12-25 on `main`, in Baseball: `say` trained AL, a person trained BO (18 of 18 words accepted), then 7 of the 9 words matched in the field. FIRST and SHORTSTOP came back as 4 (third); there was background noise during the training. Retrained in a quiet room the same day: 18 of 18 accepted and all nine words matched, FIRST and SHORTSTOP included; CENTERFIELD came back as 1 (pitcher) once and was right when repeated. `mbx` `record` and `log` show each match and its certainty.
