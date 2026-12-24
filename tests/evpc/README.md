# TI-99/4A with EVPC

`docs/console-vdp.md`. Launch with `-MCPServer YES -AutomationMenu YES`, with `ti99_4ev.zip` and `ti99_evpc.zip` in the ROMs folder and 32K memory expansion. MAME: `mame ti99_4ev -ioport:peb:slot2 32kmem -ioport:peb:slot5 evpc`.

1. Settings > Emulator > Console: TI-99/4A with EVPC. Expected: `EVPC DIP-SW` beside the TI logo, VDP V9938 in `state`, `EVPC R12 >1400` in `cru`. The same as MAME's screen.
2. TI BASIC, `CALL EVPC`. Expected: "Enhanced Video Processor Card v0.14" in 80 columns, as in MAME. `I`: Palettenchip 8 Bit, V9938, 128 KBytes, X-RAM 64 KBytes, NOVRAM-Status In Ordnung.
3. FCTN-9, then `G` `J` (defaults) and `S` `J` (save). Expected: the header says "Konfiguration Nr. 1 … gültig".
4. EVPC setup: CALL EVPC (NOVRAM), then reset. Expected: `EVPC NOVRAM`. Quit and relaunch: still `EVPC NOVRAM`.
5. Extended BASIC runs a program. Save a state, change to the TI-99/4A, load the state. Expected: the EVPC console returns and the program is there.
6. On the TI-99/4A, fit the CorComp memory card at >1400, then choose the EVPC console. Expected: refused, naming both.
7. HSGPL fitted, switch at Flash; Editor/Assembler option 5, `DSK1.HSGPL80` from a copy of SNUG's disk. Expected: its Main Window; `H` lists the chips as MAME does.

Last run: 2026-12-24, passed.
