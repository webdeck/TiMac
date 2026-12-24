# Cycle counter

Last run: 2026-12-24, passed on the TI-99/4A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, 32K expansion (`ramdisk` `set` `memory` `32k`), CPU Explorer open.

1. `pause`, then `poke` >A000 with `0201 0005 0601 16FE 10FF` (LI R1,5; DEC R1; JNE; JMP $) and set the PC to >A000.
2. `cycles` `start` from >A000 to >A008, then `step` 31 times. Expected: 158 cycles, count 1 (20 + 5 x 14 + 4 x 14 + 12, with 4 wait states per word of 8-bit RAM).
3. `cycles` `start` from >A004 to >A004, PC back to >A000, `step` 30. Expected: last, min, max and average 28, count 4.
4. `cycles` `start` from >0900 to >0ABE, then `resume` and `reset`. Expected: the count grows, and the CPU Explorer's results line matches `cycles`.
5. `start` with `from` `zz`: an error. `stop`: Off, and the CPU Explorer's box is unchecked.
