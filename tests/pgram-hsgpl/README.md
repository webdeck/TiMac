# PGRAM and HSGPL cards

Last run: 2026-12-24, passed on the TI-99/4A.

Setup: TiMac Test with `-MCPServer YES -AutomationMenu YES`, a cartridge folder granted, MAME installed, and a folder with MAME's `ti99_4a.zip`.

1. `python3 compare.py pgram ROMS CARTS`. Expected: `same 87 reads` for the PGRAM and again for the PGRAM+ (banks, write protect, DSR RAM, GRAM by base, clock).
2. `python3 compare.py flash ROMS CARTS`. Expected: `same 67 reads` (chip IDs, programming, data protection, polling, DSR pages, GRAM, card off).
3. `python3 compare.py normal ROMS CARTS`. Expected: `same 44 reads`. The console starts from the card's flash (ROM banks, module banks, RAM, MBX and SuperCart banking).
4. Copy Extended BASIC into a PGRAM with a program that reads each 8K of its GROM and ROM and writes it to the card, remove the cartridge, turn on CRU bits 1 to 4 and `BLWP @0`. Expected: the menu lists TI EXTENDED BASIC, and `10 PRINT 6*7` runs.
5. Pause, `save_state`, reset, `load_state`. Expected: Extended BASIC goes on. Quit, start again, turn the bits on. Expected: it's still in the card.
6. Settings > Cartridges: each control changes `gromcards` `state`; a CRU address another card has is refused with its name; a file that isn't 512K is refused.

7. HSGPL software: load the four chips of a set-up card (MAME's nvram files) and reset. Expected: a "PRESS ANY KEY, SELECT GRM-BASE" title; `1` shows GRM-BASE #1. TI BASIC, `CALL HSGPL`, `+`, `F`, `DSK1.TICALC`, `L` writes TI-CALC (extracted from its archive) into bank 1: it's in the menu of base 1, and runs.
8. PGRAM software: TIPI off, **Clear**, then set it up from the PGSYSTEM disk as in `docs/memory-cards.md`. Expected: `CALL PG` opens the same menu as MAME's; 1 (Initialize), then 2 with `DSK1.PARSEC` in GRAM Kracker format, and Parsec is in the console's menu and starts.

Not tested: **Load flash chip** with a real file through the Open panel (`gromcards` `load` does the same).
