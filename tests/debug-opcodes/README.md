# Classic99 debug opcodes, sprite limit

Last run: 2026-12-24, passed on the TI-99/4A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `carts` granted, 32K expansion, CPU Explorer open.

## Debug opcodes

`pause`, then `poke` >A000 with `0201 1234 0121 1001 A040 0113 0111 0113 0110 10FF` and >A040 with `R1 is >%X (%u)` and a zero byte.

1. `debug_log` `enabled` false. PC to >A000, `step` 6. Expected: PC >A010, nothing printed.
2. `debug_log` `enabled` true. PC to >A000, `resume`. Expected: paused at >A00C, the log and the CPU Explorer's Debug Log say `R1 is >1234 (4660)`, and `breakpoints` shows `Breakpoint opcode by >A00A` as the last hit.
3. `resume`. Expected: paused at >A010, `state` says Speed Maximum.
4. `resume`. Expected: running, Speed Normal.

`>0114` (quit) is checked by reading the code only, as it ends the test.

## Sprites

In Extended BASIC: `10 CALL CLEAR :: FOR I=1 TO 6 :: CALL SPRITE(#I,64+I,7,100,I*20) :: NEXT I`, `20 GOTO 20`, `RUN`. Take a `screenshot` with the Built-in TMS9918A and the pico9918-core TMS9918A.

5. Show more than 4 sprites on a line off: `A B C D`. On: `A B C D E F`, and `state` still shows the fifth sprite flag (status >44). A console reset and a new run: still six.
