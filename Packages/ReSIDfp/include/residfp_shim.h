// A C interface to libresidfp's reSIDfp::residfp, for Swift (TiMac's SID Master 99).
// GPL-2.0-or-later, as libresidfp.

#ifndef RESIDFP_SHIM_H
#define RESIDFP_SHIM_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct residfp_shim residfp_shim;

/// model: 0 = MOS6581, 1 = CSG8580. Sinc resampling from clockFrequency to sampleRate.
residfp_shim *residfp_shim_create(int model, double clockFrequency, double sampleRate);
void residfp_shim_destroy(residfp_shim *sid);
void residfp_shim_set_model(residfp_shim *sid, int model);
void residfp_shim_reset(residfp_shim *sid);
void residfp_shim_write(residfp_shim *sid, int reg, unsigned char value);
/// Runs `cycles` SID clocks; returns the samples written to `buf` (room for ceil(cycles × rate / clock) + 1).
int residfp_shim_clock(residfp_shim *sid, unsigned int cycles, short *buf);
/// A register as the chip would read it, without side effects (>1B: voice 3's oscillator, >1C: its envelope).
unsigned char residfp_shim_peek(residfp_shim *sid, int reg);
int residfp_shim_state_size(residfp_shim *sid);
int residfp_shim_save_state(residfp_shim *sid, char *buffer, int size);
void residfp_shim_restore_state(residfp_shim *sid, char *buffer, int size);
const char *residfp_shim_version(void);

#ifdef __cplusplus
}
#endif

#endif
