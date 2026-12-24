# Step Back

Last run: 2026-12-24, passed on the TI-99/4A with the PICO9918 PRO and the built-in TMS9918A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, 32K expansion.

1. `step_back` with `enabled` true, `pause`. Compare registers, scratchpad, expansion RAM, VRAM and VDP registers (`state`, `peek`) before `step` with `count` N, after `step_back` with the same `count`, and after `step` N again. Do it at random points of the title screen, Parsec and a running Extended BASIC program. Expected: all the same both ways, but for the VDP status byte's frame flag, which every step sets.
2. Run Extended BASIC for a second, `pause`, `step_back` with `count` 1000000, `resume`. Expected: about a million undone, in well under a second, and the machine goes on from there.
3. SuperAMS: write >1234 to >3000 with page 5 mapped, map page 6, write >5678. Expected: stepping back shows >1234 again, then what was there.
4. `MOVB R1,@>8400`, then `step_back` with a large `count`. Expected: it stops after undoing that instruction and names the sound chip.
5. `SBO 0` with R12 >1100 (a disk card). Expected: `step_back` stops before it and names an expansion card.
6. CPU Explorer: **Record for Step Back** enables the Step Back button after a step; the note shows beside the box.
7. Speed: count loops for 3 s at Emulator > Speed > Maximum, recording off and on. Expected: within a few percent (1.88 and 1.86 million instructions a second on 2026-12-24).
