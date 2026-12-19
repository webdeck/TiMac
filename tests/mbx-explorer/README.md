# MBX Explorer

Checks the MBX Explorer, its breakpoints and the matching MCP `mbx` actions (`docs/mbx.md`).

## Setup

As `tests/mbx/README.md`, with `mbx_championship_baseball.rpk` inserted. `open_window` `{"window": "mbxExplorer"}` with each `tab`.

## Steps and expected results

1. Window > MBX Explorer (⌥⇧⌘K) opens it. Every tab draws, and text and rows stay in place when you pause and resume.
2. `mbx` `set` `enabled` false with the window open: it says No MBX and where to turn it on. Plug it in again: the tabs come back.
3. `pause`, then Step and Step Over in the window or by `step` (`count` 100): each PC follows the one before or is a branch target, and Step Over at a JSR or BSR stops at the instruction after it. `resume`: >8379 still grows by 60 a second.
4. Paused, change X on the CPU tab and a RAM row on the Memory tab (not near S): `registers` and `peek` show the new values. A `poke` at >E000 is refused.
5. Ignore Idle Reports off: `record`, then start the game and press GO: the log names every message, with no unknown ones, and shows Set Up Keypad and the keypad's answers. `reset` while recording: it carries on.
6. `breakpoints` `set` one of each kind: 20 at >E079, 21 and 22 at >3FFE, 23 at 17. Power cycle, then play: each stops with the right address and value and opens the MBX Explorer, even if it was closed. A `peek` at the address doesn't count.
7. Step once, `save_state`, `resume`, `pause`, `load_state`: `registers` and RAM match the saved ones.
8. Speech tab: the scope moves when the MBX speaks, and is labeled Microphone while it listens.
9. In a game of Baseball, `record` with Ignore Idle Reports on: no new joystick or `Keypad: none` entries while nothing is touched. A key, a button, each stick direction (fully left included) and a knob turn are each logged. Turned off, the idle reports come back.

Tested 2026-12-16: all steps.

Run 2026-12-18 (TiMac Test build, MCP tools): steps 1–5 and 7 passed; step 6: kinds 20 (at >E655; >E079 wasn't reached on a power cycle) and 22 hit and opened the window, 21 and 23 didn't fire in the part of Baseball reached; step 8 (scope) not checked; step 9: idle reports hidden and back, key/stick/knob entries not checked.
