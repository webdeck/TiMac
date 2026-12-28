# 9901 mask-write test

Writes to CRU bits 1–15 set 9901 interrupt mask bits only. INT7–INT15 share pins with P15–P7, but a write to bit 15 must not drive P7 (CRU 23, the CS2 motor). Same as MAME `tms9901_device::write_bit`. See **Interrupts and timer** in `docs/interrupts.md`.

`make_call_load.py` holds the program (at >3000) and prints the Extended BASIC lines that load and run it:

| At | Code | Effect |
|---|---|---|
| >3008 | `LI R12,0` | console 9901 |
| >300C | `SBZ 23` | CS2 motor off |
| >300E | `SBO 15` | INT15 mask on; the motor must stay off |
| >3010 | `JMP $` | XB hangs here |

Last run: 2026-12-18 (test build, MCP tools: `open`, `menu`, `type`, `state`), passed.

## Steps

1. Build the `TiMac` scheme and launch it with Extended BASIC and two tapes (any `.wav`, for example 20 s of silence; under automation the first goes to CS1, the second to CS2):
   `open -g -a <built TiMac.app> library/carts/LANGUAGE/BASIC/extended_basic.rpk --args -AutomationMenu YES`, then `open -g -a <built TiMac.app> cs1.wav`, then `open -g -a <built TiMac.app> cs2.wav`
2. Tapes > CS2 > Record. Its status reads "Recording": GROM's power-up code turns both motors on.
3. Type ` 2{READY}`, then the output of `python3 tests/9901-mask-writes/make_call_load.py` (each line followed by `{ENTER}`), with the MCP `type` tool.
4. Tapes > CS2: the status reads **"Record (motor off)"** and the position stops advancing. The status refreshes on the display tick, so if it still reads "Recording", read it again a second later. Before the fix, `SBO 15` was remapped to CRU 23 and the motor came back on ("Recording").
5. Reset (⌘R) to leave the hung program. The recording is written back to `cs2.wav`, so use a scratch copy.
