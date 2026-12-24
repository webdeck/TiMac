# SuperAMS, 16 and 32 MB

Last run: 2026-12-24, passed on the TI-99/4A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, `carts` granted, CPU Explorer open. For each size, `ramdisk` `set` with `memory` `sams16` (top page >0FFF) or `sams32` (>1FFF), then `pause`.

1. `poke` >2000 with a program that maps the top page at >A000 (`LI R12,>1E00`, `SBO 0`, the page byte-swapped to >4014, `SBO 1`), writes >5AA5 to >A000, reads >4014 and >A000, maps page >0A, and reads >A000. PC to >2000, `step` 14. Expected: >4014 reads back >FF0F (16 MB) or >FF1F (32 MB), >A000 reads >5AA5 in the top page and >FF00 (the power-up pattern) in page >0A.
2. `save_state`, `load_state`. Expected: it restores, paused at the same PC. The file is 16 or 32 MB.
3. The app's resident memory (`ps -o rss`) grows only when a larger size is chosen, not at launch.
