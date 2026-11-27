# Keyboard, pasting, joysticks and mouse

Testing with `open -g -a` and `app_type` is in CLAUDE.md (**Debugging the running app**).

## Pasting text

- **Edit > Paste to TI Keyboard** (⇧⌘V; ⌘V while the emulator window is key, caught in its key monitor) types the clipboard through `TextPaster` (`Emulator/TextPaster.swift`). While pasting, the item becomes Stop Pasting (⌘.).
- Each character becomes a Mac key (US layout) plus Shift, sent through `KeyboardMatrix.setKeyPressed`, so it follows the same maps as typing: FCTN symbols come from the shift maps, and other shifted characters press TI SHIFT 30 ms before the key. Characters with no TI key are skipped; CR, LF and CR LF are Enter; tab is a space.
- Real-time pacing: 60 ms held (100 ms for the 99/4's delayed SHIFT combos), 60 ms released, 400 ms after Enter. Case is kept (Alpha Lock still applies); on the 99/4, letters are typed unshifted, since SHIFT makes them symbols there.
- On the 99/4, a shifted character with its own mapping (`+ _ : " < > ? ^`) presses TI SHIFT too: the 99/4's shifted maps rely on Mac Shift holding it (before, they typed the plain key, e.g. `+` as `O`).
- Tested in TI BASIC on the 4A with every printable ASCII character; on the 99/4 with `+_:"<>?^`.
- **Keyboard text input** (`Views/KeyboardTextInputView.swift`): a transparent accessibility text area over the emulator screen (the screen itself is `accessibilityHidden`, so hit tests find it). It takes no mouse or key events. Text written to its value or selected text goes to `TextPaster.typeText`, which queues after anything still typing. Its value is a transcript of what it has typed (last 4096 characters), so writers can read it back; a value that starts with the transcript types only what follows.
- `typeText` (not clipboard paste) understands an escape notation, case-insensitive: `{FCTN+X}`, `{CTRL+M}`, `{SHIFT+E}`, `{CTRL+FCTN+1}` (modifiers down first, then one key: a letter, digit, unshifted symbol, ENTER or SPACE; no FCTN or CTRL on the 99/4), `{ENTER}`, `{SPACE}`, `{WAIT ms}` (up to 60000), `{ALPHA ON}`/`{ALPHA OFF}` (until the window next becomes key), and `{{` for `{`. Anything else in braces is typed literally.

## Key event pacing

- Mac key events go through `KeyboardMatrix.applyKeyEvent`, which stretches taps too short for KSCAN: a key is held at least 60 ms, a later press waits until a stretched key has been up 30 ms, and a modifier's release waits 10 ms past the last key released under it. Bursts of events (synthetic ones send key-down and key-up together) are typed one key at a time, in order. Ordinary typing is never delayed. `releaseAllKeys()` cancels anything scheduled.
- Background key events from the computer-use `app_key` tool reach the emulator window this way: letters (always unshifted), digits, space, Return, and the arrows/Escape/Tab (joystick 1). The tool won't send punctuation or Shift in the background; for those, use `app_type` into the keyboard text input (see **Pasting text**).

## Joysticks

- TI joysticks are read through the keyboard matrix: joystick 1 is column 6, joystick 2 is column 7, with rows 0–4 for fire, left, right, down and up.
- `KeyboardMatrix.isKeyPressed` ORs in `GameControllerJoysticks`, so the keyboard joystick keys still work. Those keys are the arrows, Q, keypad 4/5/6/8, I/J/K/M, Y, Escape and Tab.
- **Keys that are a joystick and a key** (`KeyboardMatrix.joystickKeys`): the arrows are joystick 1 and the cursor keys (FCTN-E/S/D/X; SHIFT on the 99/4), Q is joystick 1 fire and Q; I/J/K/M are joystick 2 up/left/right/down and Y its fire, as in the split keyboard. Pressing both at once made programs that read the joystick and the keyboard, like Hunt the Wumpus, move twice per press. Now only the joystick line goes in the matrix; `isKeyPressed` adds the key's own cells only if software hasn't read that joystick's column (matrix column 6 or 7) in the last 500 ms. KSCAN's full-keyboard modes never read them, so typing and editing keep the keys. On the 99/4 a SHIFT combo's key still follows SHIFT by 40 ms. With the mechatronic mouse attached the columns are never read, so these are plain keys.
  - Tested on the 4A: Hunt the Wumpus moves one room per arrow; XB editing with ←/→; Q and I/J/K/M/Y type at the prompt; `CALL JOYST(1)` gives -4 0 for ←, 0 4 for ↑; `CALL JOYST(2)` gives -4 0, 0 4, 4 0, 0 -4 for J, I, K, M; `CALL KEY(2,K,S)` gives 18 for each Y or Tab. On the 99/4: TI BASIC editing with ←/→, Q types q and SHIFT+Q quits, Hunt the Wumpus moves one room per arrow and Q fires, `CALL JOYST(2)` and `CALL KEY(2)` as on the 4A.
  - **Testing fire:** KSCAN reads the fire line live (the 4A ROM reports it as Q's or Y's matrix index, the 99/4's sets "new key" on every call), so a 60 ms `app_key` tap can fall between a slow BASIC loop's calls; hold it 150 ms (computer-use `hold_key`). In XB, `CALL JOYST` runs KSCAN too and takes the new-key status, so test `CALL KEY` fire in a loop without `CALL JOYST`.
- The first two connected controllers are joysticks 1 and 2. The d-pad and left thumbstick (≥ 0.5) steer, and any face button, shoulder or trigger fires.
- The handlers write on the main queue into fixed, never-reallocated storage that the CPU thread reads.
- No sandbox entitlements were needed for the controllers tested. If one isn't detected, try the App Sandbox USB/Bluetooth hardware options.
- Monitoring starts in `TI994AApp.init()`.
- **Alpha Lock** (4A, `TMS9901CRU.readKeyboardRow`, as MAME's `psi_input_4a`): with P5 (bit 21) low, only INT7 (row 4) reads Alpha Lock; the other rows still read the selected column. Settings > Emulator > **Alpha Lock Blocks Joystick Up** (`TMS9901CRU.alphaLockBlocksJoystickUpKey`, `AlphaLockBlocksJoystickUp`, off by default; MAME's "Alpha Lock blocks joystick up" is on by default) emulates the hardware bug: Alpha Lock (Caps Lock) on blocks joystick up (row 4 of columns 6–7), mouse included. Tested in Extended BASIC: lower and upper case typing; `CALL JOYST` with Alpha Lock on gives 4 for up with the setting off and nothing with it on, -4 down either way.

### Mechatronic mouse

- Settings > Emulator > Joystick Port: Joysticks (default) or Mechatronic Mouse (`MechatronicMouse.defaultsKey`, `JoystickPortMouse`). The mouse replaces both joysticks (keys and controllers); switching needs no reset. A system reset resets it.
- **Protocol.** Motion comes back on the left/right/down lines as a 3-bit step, (step - 1) & 7 (+3 to -4, 7 = none); bigger motions are split over several reads. Fire is button 1 (Mac left click), up is button 2 (right click), both active low.
- The 9901 calls `writePort` on every column-line change: 1 for stick 1, 2 for stick 2, 0 for any other column (MAME reports only joystick columns). Rows 0-4 of the joystick columns read `readPort()`, rows 5-7 read 1.
- **Deviation from MAME.** MAME samples on stick 1 -> 2 and swaps axes on stick 2 -> 1. That broke TI-Artist's `MECHA` driver (source in the TI-Artist package: `IN` selects >06, then >07, then STCRs bits 4-7, twice per call, then LDCR 0): TI-Artist calls KSCAN between calls, which leaves stick 2 selected, so every `IN` swapped the axes again and the pointer only moved diagonally. Now, as on the adapter, only a direct stick 1 -> 2 pulse acts: it latches the current axis's step and flips to the other axis; deselecting resets to X.
- **Capture** (`MouseCapture`, main thread): a click on the emulator screen hides the pointer and detaches it (`CGAssociateMouseAndMouseCursorPosition`), makes the emulator window key (the capturing click is swallowed, so it wouldn't be otherwise), and shows a subtitle. Escape in any window, or the window or app losing focus, releases it. Motion is the events' raw deltas at 0.5 counts per point (MAME's 50% sensitivity), accumulated under a lock and drained by the CPU thread.
- Tested with TI-Artist 2.01 and `DSK1.MECHA` (from Extended BASIC, TIPI DSK1), and with a test cartridge that runs the driver's read sequence.
