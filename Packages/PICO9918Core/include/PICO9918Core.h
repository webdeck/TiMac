// The pico9918-core API the emulator uses. The core's headers stay in the submodule;
// the symlinks here (headers, gpu, impl, platform) and the generated pico9918_build_config.h
// let the core's own includes resolve from here.

#ifndef PICO9918CORE_H
#define PICO9918CORE_H

// The library's public defines, as CMake passes them to its users
#ifndef PICO9918_STATIC
#define PICO9918_STATIC 1
#endif
#ifndef PICO9918_TEXT80_8BPP
#define PICO9918_TEXT80_8BPP 1
#endif

#ifndef PICO9918_V9938_BASE
#define PICO9918_V9938_BASE 1
#endif

#include "pico9918.h"
#include "pico9918_frame.h"
#include "pico9918_config.h"
#include "pico9918_debug.h"
#include "gpu/gpu.h"
#include "timac_v9938.h"

/// From the core's overlay/diag.h, which isn't among the public headers: builds the overlay's font
void pico9918_diag_init(void);

#endif
