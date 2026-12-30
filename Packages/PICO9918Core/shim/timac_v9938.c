// See timac_v9938.h.

#include "timac_v9938.h"

#include "impl/pico9918_priv.h"
#include "pico9918_config.h"
#include "pico9918_debug.h"

#include <string.h>

PICO9918_STATIC_ASSERT(TIMAC_V9938_VRAM_BYTES == PICO9918_VRAM_BYTES, "VRAM size");

/** \brief pico9918_v9938_t before its last field, a diagnostics counter alpha 3 added: without it,
    states saved with alpha 2 (TiMac 2.0 beta 1 to 4) still load */
#define SAVED_V9938_BYTES offsetof(pico9918_v9938_t, gpuCmdUs)
PICO9918_STATIC_ASSERT(SAVED_V9938_BYTES == 80, "saved V9938 state layout");

typedef struct
{
  uint8_t v9938[SAVED_V9938_BYTES];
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
  const uint32_t address  = pico9918_v9938_cpu_addr_impl(tms9918);
  tms9918->currentAddress = current;
  return address;
}

int timac_v9938_palette_latch(pico9918_t* tms9918)
{
  return tms9918->v9938.palStage ? tms9918->v9938.palLatch : -1;
}

uint8_t* timac_v9938_vram(pico9918_t* tms9918)
{
  return tms9918->vram.bytes;
}

uint8_t timac_v9938_status(pico9918_t* tms9918, uint8_t reg)
{
  return pico9918_v9938_status_peek(tms9918, reg);
}

void timac_v9938_set_register(pico9918_t* tms9918, uint8_t reg, uint8_t value)
{
  if (reg >= 47 || (reg >= 24 && reg < 32)) return;
  if (reg < 24)
  {
    pico9918_v9938_write_reg(tms9918, reg, value);
    value = TMS_REGISTER(tms9918, reg);
  }
  /* the store again, for what else it does: the mode and palette follow it at once */
  pico9918_debug_reg_write(tms9918, reg, value);
}

/** \brief replace the low byte of \p word, or with \p high the bits of \p mask above it */
static uint16_t set_byte(uint16_t word, bool high, uint8_t value, uint8_t mask)
{
  return (uint16_t)(high ? (word & 0xFF) | ((value & mask) << 8) : (word & 0xFF00) | value);
}

void timac_v9938_set_status(pico9918_t* tms9918, uint8_t reg, uint8_t value)
{
  pico9918_v9938_t* const v = &tms9918->v9938;
  switch (reg)
  {
  case 0: pico9918_debug_status_write(tms9918, PICO9918_SR_STATUS, value); break;
  case 1:
    pico9918_debug_status_write(tms9918, PICO9918_SR_IDENT,
                                (uint8_t)((TMS_STATUS(tms9918, PICO9918_SR_IDENT) & ~PICO9918_SR1_HF) |
                                          (value & PICO9918_SR1_HF)));
    break;
  case 3:
  case 4: v->collisionX = set_byte(v->collisionX, reg == 4, value, 1); break;
  case 5:
  case 6: v->collisionY = set_byte(v->collisionY, reg == 6, value, 3); break;
  case 7: v->cmd.color = value; break;
  case 8:
  case 9: v->cmd.borderX = set_byte(v->cmd.borderX, reg == 9, value, 1); break;
  default: break;
  }
}

timac_v9938_command_t timac_v9938_command(pico9918_t* tms9918)
{
  const pico9918_v9938_cmd_t* const c = &tms9918->v9938.cmd;
  return (timac_v9938_command_t){c->op, (uint16_t)(c->asx & c->xmask), (uint16_t)(c->sy & 0x3FF),
                                 (uint16_t)(c->adx & c->xmask), (uint16_t)(c->dy & 0x3FF)};
}

size_t timac_v9938_state_size(void)
{
  return sizeof(timac_v9938_state_t);
}

void timac_v9938_save(pico9918_t* tms9918, void* out)
{
  timac_v9938_state_t state;
  memset(&state, 0, sizeof(state));
  memcpy(state.v9938, &tms9918->v9938, SAVED_V9938_BYTES);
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
  memcpy(&tms9918->v9938, state.v9938, SAVED_V9938_BYTES);
  tms9918->currentAddress      = state.currentAddress;
  tms9918->regWriteStage       = state.regWriteStage;
  tms9918->regWriteStage0Value = state.regWriteStage0Value;
  tms9918->readAheadBuffer     = state.readAheadBuffer;
}
