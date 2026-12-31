# Access timing

Times one `MOVB` to 16-bit and 8-bit RAM, the VDP, sound, speech and GROM ports, and the P-Code card's GROM ports, against a logic analyzer's measurements of a 1981 TI-99/4A ("TI Cycle Testing", `TI-99_4A Timing.pdf`).

Last run: 2026-12-30, all passed on the TI-99/4A.

1. Launch the test build with `-MCPServer YES -AutomationMenu YES -MasterVolume 0` (`docs/debugging.md`), as a TI-99/4A with the speech and P-Code ROMs.
2. `python3 tests/access-timing/access-timing.py` (15 s). It sets 32K memory, resets the console, switches the synthesizer off and on, and leaves the P-Code card off. Expected: every line `ok`, then `All passed`.

Where the expected cycles aren't the document's:

- **GROM address read (53–54, not 47) and address write (59–60 then 53–54, not 53 then 59)** follow MAME. The document's text gives 53 for a data read but its trace shows 47; TI-ACID, right on a real console, has TiMac's 53 (`docs/interrupts.md`).
- **P-Code card:** the document's console GROM holds × 447/375, its estimate, to the nearest cycle. Nobody measured the card.

The script clears R0 before the loops: a leftover >60 would send Speak External, and writes then wait while the FIFO is full.
