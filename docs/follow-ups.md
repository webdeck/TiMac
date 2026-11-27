# Possible follow-ups

- Review Module Library support via alternative GROM bases (MAME -gromport multi)
- Add support for RS232 card
- Add support for P-Code card
- Add support for GRAM Kracker
- Add support for SID Master 99
- Add support for FORTi card
- Add support for Grommy2 and TPphOS 9t9
- Add support for MBX
- Add support for the >1B00 DSR debugger built into the console ROM and utilizing the E/A DEBUG (Single Step Card) - like the PC99 Emulator
- Add support for PPEB features not already supported otherwise: Math Co-Processor, Digi-Port audio, MYARC 512k memory, Action-Replay save-state system
- Add support to emulate the Geneve 9640 (TMS9995 + V9938) (with or without GenMod + 2MB MEMEX card)
- Add Bug99 debugger support
- Expose the memory heatmap
- Add cassette support
- Documentation
- Licensing compliance
- TIPI mouse: send `MOUSE buttons dx dy` from `TIPIDSR` (see `docs/tipi.md`)
- Make the TIPI CRU address configurable (>1000 now). The TIPI DSR handles `CALL FILES` and sets up disk buffers only at >1100, as a real TIPI standing in for the floppy controller (see `docs/tipi.md`)
