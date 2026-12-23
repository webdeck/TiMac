// What TiMac needs of pico9918-core's V9938 base that the core's public API doesn't reach:
// fitting it as a chip of its own, its 128K of VRAM, and its state for a saved state.

#ifndef TIMAC_V9938_H
#define TIMAC_V9938_H

#include "pico9918.h"

#include <stddef.h>

/// 128K, then the 64K of expansion RAM
#define TIMAC_V9938_VRAM_BYTES 0x30000

/// Makes the core a plain V9938: all four ports, no F18A unlock, no splash
void timac_v9938_fit(pico9918_t* tms9918);

/// The V9938 answers (it's the base, and no F18A unlock is in force)
bool timac_v9938_active(pico9918_t* tms9918);

/// Ports 2 and 3 are the V9938's palette and indirect register ports
bool timac_v9938_has_ports(pico9918_t* tms9918);

/// The VRAM address the data port uses `offset` accesses from now, in G6 and G7 after interleaving;
/// 0xFFFFFFFF with no memory behind it
uint32_t timac_v9938_address(pico9918_t* tms9918, int offset);

uint8_t* timac_v9938_vram(pico9918_t* tms9918);

/// Status register `reg`, without the side effects of reading it
uint8_t timac_v9938_status(pico9918_t* tms9918, uint8_t reg);

/// The port latches, command engine and blink state (VRAM, registers and palette are read elsewhere)
size_t timac_v9938_state_size(void);
void timac_v9938_save(pico9918_t* tms9918, void* out);
void timac_v9938_load(pico9918_t* tms9918, const void* in);

#endif
