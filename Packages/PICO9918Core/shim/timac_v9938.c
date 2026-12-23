// See timac_v9938.h.

#include "timac_v9938.h"

#include "impl/pico9918_priv.h"
#include "pico9918_config.h"

#include <string.h>

PICO9918_STATIC_ASSERT(TIMAC_V9938_VRAM_BYTES == PICO9918_VRAM_BYTES, "VRAM size");

typedef struct
{
  pico9918_v9938_t v9938;
  uint32_t currentAddress;
  uint8_t regWriteStage;
  uint8_t regWriteStage0Value;
  uint8_t readAheadBuffer;
} timac_v9938_state_t;

void timac_v9938_fit(pico9918_t* tms9918)
{
  pico9918_set_chip(tms9918, PICO9918_CHIP_PICO9918);
  tms9918->features &= (uint8_t)~PICO9918_FEAT_OVERLAY;

  uint8_t* const config = pico9918_config(tms9918);
  pico9918_config_defaults(config);
  config[PICO9918_CONF_VDP_BASE]  = PICO9918_BASE_V9938;
  config[PICO9918_CONF_MDE1_MODE] = PICO9918_MDE1_ACTIVE_HIGH;
  config[PICO9918_CONF_F18A_MODE] = PICO9918_F18A_BLOCK;
  pico9918_config_apply_now(tms9918, true);
}

bool timac_v9938_active(pico9918_t* tms9918)
{
  return PICO9918_V9938_ACTIVE(tms9918);
}

bool timac_v9938_has_ports(pico9918_t* tms9918)
{
  return PICO9918_V9938_PORTS(tms9918);
}

uint32_t timac_v9938_address(pico9918_t* tms9918, int offset)
{
  const uint32_t current  = tms9918->currentAddress;
  tms9918->currentAddress = (current + (uint32_t)offset) & 0x1FFFF;
  const uint32_t address  = pico9918_v9938_cpu_addr(tms9918);
  tms9918->currentAddress = current;
  return address;
}

uint8_t* timac_v9938_vram(pico9918_t* tms9918)
{
  return tms9918->vram.bytes;
}

uint8_t timac_v9938_status(pico9918_t* tms9918, uint8_t reg)
{
  return pico9918_v9938_status_peek(tms9918, reg);
}

size_t timac_v9938_state_size(void)
{
  return sizeof(timac_v9938_state_t);
}

void timac_v9938_save(pico9918_t* tms9918, void* out)
{
  timac_v9938_state_t state;
  memset(&state, 0, sizeof(state));
  state.v9938               = tms9918->v9938;
  state.currentAddress      = tms9918->currentAddress;
  state.regWriteStage       = tms9918->regWriteStage;
  state.regWriteStage0Value = tms9918->regWriteStage0Value;
  state.readAheadBuffer     = tms9918->readAheadBuffer;
  memcpy(out, &state, sizeof(state));
}

void timac_v9938_load(pico9918_t* tms9918, const void* in)
{
  timac_v9938_state_t state;
  memcpy(&state, in, sizeof(state));
  tms9918->v9938               = state.v9938;
  tms9918->currentAddress      = state.currentAddress;
  tms9918->regWriteStage       = state.regWriteStage;
  tms9918->regWriteStage0Value = state.regWriteStage0Value;
  tms9918->readAheadBuffer     = state.readAheadBuffer;
}
