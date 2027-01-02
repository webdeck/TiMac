# GPU palette change on the horizontal trigger

`hsyncpal.a99` runs a GPU program on every line (VR50 bit >40) that sets the backdrop's palette entry from the scanline at >7000: green below 96, red from 96. On an F18A the change shows on the line the program was woken on.

Last run: 2027-01-01 (test build, pico9918-core v1.3.2, Apple silicon, and the Intel build under Rosetta), as below.

## Steps

1. Assemble it into a folder of its own: `xas99.py -R hsyncpal.a99 -o <folder>/hsyncpal.obj`.
2. Test build with the MCP server (`CLAUDE.md`), 32K memory, `open -g -a <app> <folder>`. Settings > Video: F18A, PICO9918 or PICO9918 PRO.
3. `load_object` `files` `["hsyncpal.obj"]`, `start` `START`, then `screenshot`.
4. `pause`, `resume`, `screenshot` again.

## Expected

The frame is 240 lines, and picture line 0 is its line 24. In the middle column, on all three chips:

- Picture lines 0-95 (frame lines 24-119) are green, and lines 96-191 red.
- Green on lines 1-96, with line 0 red, means the GPU ran after the line was colored, as before this was fixed.
- The same after pausing and resuming.

Then play `GIGACART_CINEMA_128MiB.rpk` on the F18A: no bands of wrong pixels (**GPU pacing** in `docs/console-vdp.md`).
