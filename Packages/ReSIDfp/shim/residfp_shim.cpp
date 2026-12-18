// A C interface to libresidfp's reSIDfp::residfp, for Swift (TiMac's SID Master 99).
// GPL-2.0-or-later, as libresidfp.

#include "residfp_shim.h"
#include "residfp/residfp.h"
#include "siddefs-fp.h"

struct residfp_shim {
    reSIDfp::residfp sid;
};

static reSIDfp::ChipModel chipModel(int model) {
    return model == 1 ? reSIDfp::CSG8580 : reSIDfp::MOS6581;
}

residfp_shim *residfp_shim_create(int model, double clockFrequency, double sampleRate) {
    residfp_shim *shim = new residfp_shim;
    shim->sid.setChipModel(chipModel(model));
    shim->sid.setSamplingParameters(clockFrequency, reSIDfp::RESAMPLE, sampleRate);
    return shim;
}

void residfp_shim_destroy(residfp_shim *sid) { delete sid; }
void residfp_shim_set_model(residfp_shim *sid, int model) { sid->sid.setChipModel(chipModel(model)); }
void residfp_shim_reset(residfp_shim *sid) { sid->sid.reset(); }
void residfp_shim_write(residfp_shim *sid, int reg, unsigned char value) { sid->sid.write(reg & 0x1f, value); }
int residfp_shim_clock(residfp_shim *sid, unsigned int cycles, short *buf) { return sid->sid.clock(cycles, buf); }
unsigned char residfp_shim_peek(residfp_shim *sid, int reg) { return sid->sid.peek(reg & 0x1f); }
int residfp_shim_state_size(residfp_shim *sid) { return sid->sid.stateSize(); }
int residfp_shim_save_state(residfp_shim *sid, char *buffer, int size) { return sid->sid.saveState(buffer, size); }
void residfp_shim_restore_state(residfp_shim *sid, char *buffer, int size) { sid->sid.restoreState(buffer, size); }
const char *residfp_shim_version(void) { return residfp_version_string; }
