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

/// The first byte of a palette write waiting for its second, or -1
int timac_v9938_palette_latch(pico9918_t* tms9918);

uint8_t* timac_v9938_vram(pico9918_t* tms9918);

/// Status register `reg`, without the side effects of reading it
uint8_t timac_v9938_status(pico9918_t* tms9918, uint8_t reg);

/// The bit of S#2 that says the beam is outside the picture (VR), for the virtual line just rendered.
/// The core's own never comes on with IL and EO: it compares a line number of 8 bits with 384 or 424.
/// shortcut: drop this when pico9918-core fixes it (tools/v9938-check says so)
uint8_t timac_v9938_retrace(pico9918_t* tms9918, uint16_t line);

/// Sets R#0-R#23 as a program's write does; stores R#32-R#46 without feeding or starting a command
void timac_v9938_set_register(pico9918_t* tms9918, uint8_t reg, uint8_t value);

/// Sets what status register `reg` reads, but for S#2, the engine's and the beam's live state
void timac_v9938_set_status(pico9918_t* tms9918, uint8_t reg, uint8_t value);

typedef struct
{
  uint8_t op; ///< R#46's high nibble, 0 when idle
  uint16_t sx, sy, dx, dy; ///< the next dot or byte, in pixels
} timac_v9938_command_t;

/// How far the command in flight has got
timac_v9938_command_t timac_v9938_command(pico9918_t* tms9918);

/// The port latches, command engine and blink state (VRAM, registers and palette are read elsewhere)
size_t timac_v9938_state_size(void);
void timac_v9938_save(pico9918_t* tms9918, void* out);
void timac_v9938_load(pico9918_t* tms9918, const void* in);

#endif
