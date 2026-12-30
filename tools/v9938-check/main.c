// Checks what TiMac adds to pico9918-core's V9938 (Packages/PICO9918Core/shim): fitting it, the
// ports, commands paced by rendered lines, double rows, saving and loading, and changing back.
// Run with tools/v9938-check/run.sh.

#include "PICO9918Core.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(what, want, got) check(what, (long)(want), (long)(got))
static void check(const char* what, long want, long got)
{
  if (want == got) return;
  ++failures;
  printf("FAIL %s: want %ld got %ld\n", what, want, got);
}

static void reg(pico9918_t* v, uint8_t r, uint8_t value)
{
  pico9918_write_port(v, 1, value);
  pico9918_write_port(v, 1, 0x80 | r);
}

static uint16_t rows    = 240;
static uint32_t trigger = 216;

/** \brief one line as PICO9918VDP renders it, with the frame interrupt after the trigger line */
static void line(pico9918_t* v, uint16_t y)
{
  static uint16_t pixels[552];
  pico9918_scanline_params_t scan = {552, rows, false, 0};
  pico9918_frame_scanline(v, y, &scan, pixels);
  pico9918_cmd_step(v, UINT32_MAX);
  if (y == trigger) pico9918_frame_end_of_scanline(v);
}

static void frame(pico9918_t* v)
{
  for (uint16_t y = 0; y < rows; ++y) line(v, y);
  pico9918_frame_porch(v);
  pico9918_frame_display_t display = {480, false, 2, rows};
  trigger = pico9918_frame_end(v, 25.0f, 60.0f, &display).triggerScanline;
  rows    = display.vVirtualPixels;
}

typedef struct
{
  int retrace; ///< lines with S#2's VR on
  int hits;    ///< times S#1's HF came on
} beam_t;

/** \brief what the beam's status bits do over a frame */
static beam_t beam(pico9918_t* v)
{
  beam_t result = {0, 0};
  frame(v); // twice: the geometry follows a register a frame later
  frame(v);
  for (uint16_t y = 0; y < rows; ++y)
  {
    line(v, y);
    result.retrace += (timac_v9938_status(v, 2) & 0x40) != 0;
    result.hits += timac_v9938_status(v, 1) & 1;
    timac_v9938_set_status(v, 1, 0);
  }
  return result;
}

int main(void)
{
  pico9918_t* const v = pico9918_new();
  timac_v9938_fit(v);
  pico9918_reset(v);
  CHECK("active after a reset", 1, timac_v9938_active(v));
  CHECK("ports 2 and 3", 1, timac_v9938_has_ports(v));

  // An F18A unlock doesn't take
  for (int i = 0; i < 2; ++i) reg(v, 57, PICO9918_R57_UNLOCK);
  CHECK("no F18A unlock", 0, pico9918_unlocked(v));

  // Palette through port 2: entry 5, red 7, blue 3, green 1
  reg(v, 16, 5);
  pico9918_write_port(v, 2, 0x73);
  pico9918_write_port(v, 2, 0x01);
  CHECK("palette entry", 0xF26, pico9918_debug_palette(v, 5) & 0xFFF);

  // Graphic 4, display on, then HMMV fills 256 x 256 with >5A through the indirect port
  reg(v, 0, 0x06);
  reg(v, 1, 0x40);
  reg(v, 17, 36);
  const uint8_t fill[] = {0, 0, 0, 0, 0, 1, 0, 1, 0x5A, 0, 0xC0};
  for (size_t i = 0; i < sizeof(fill); ++i) pico9918_write_port(v, 3, fill[i]);
  CHECK("command running", 1, timac_v9938_status(v, 2) & 1);
  frame(v);
  CHECK("still running after a frame", 1, timac_v9938_status(v, 2) & 1);

  CHECK("command in flight", 0xC, timac_v9938_command(v).op);
  CHECK("part way down", 1, timac_v9938_command(v).dy > 0 && timac_v9938_command(v).dy < 256);

  // Saved mid-command: the rest of the command gives the same VRAM after loading
  uint8_t* const vram   = timac_v9938_vram(v);
  uint8_t* const memory = malloc(TIMAC_V9938_VRAM_BYTES);
  void* const state     = malloc(timac_v9938_state_size());
  memcpy(memory, vram, TIMAC_V9938_VRAM_BYTES);
  timac_v9938_save(v, state);
  int frames = 1;
  while ((timac_v9938_status(v, 2) & 1) && frames < 60) frame(v), ++frames;
  CHECK("command ends", 0, timac_v9938_status(v, 2) & 1);
  CHECK("filled to the end", 0x5A, vram[0x7FFF]);
  CHECK("nothing past it", 0, vram[0x8000]);
  memcpy(vram, memory, TIMAC_V9938_VRAM_BYTES);
  timac_v9938_load(v, state);
  CHECK("loaded mid-command", 1, timac_v9938_status(v, 2) & 1);
  CHECK("not filled yet", 0, vram[0x7FFF]);
  for (int i = 1; i < frames; ++i) frame(v);
  CHECK("filled again", 0x5A, vram[0x7FFF]);

  // R#14's bank, and the byte a read returns next
  reg(v, 14, 5);
  pico9918_write_port(v, 1, 0x34);
  pico9918_write_port(v, 1, 0x40 | 0x12);
  CHECK("write address", 0x15234, timac_v9938_address(v, 0));
  pico9918_write_port(v, 0, 0x77);
  CHECK("written", 0x77, vram[0x15234]);
  CHECK("address behind", 0x15234, timac_v9938_address(v, -1));

  // A palette write waits for its second byte
  CHECK("no palette byte", -1, timac_v9938_palette_latch(v));
  pico9918_write_port(v, 2, 0x52);
  CHECK("first palette byte", 0x52, timac_v9938_palette_latch(v));
  pico9918_write_port(v, 2, 3);
  CHECK("palette written", -1, timac_v9938_palette_latch(v));

  // Debugger edits: a register as a program writes it, and no command from R#46
  timac_v9938_set_register(v, 14, 2);
  CHECK("edited page moves the address", 0x09235, timac_v9938_address(v, 0));
  timac_v9938_set_register(v, 8, 0xFF);
  CHECK("bits R#8 lacks", 0xFB, pico9918_debug_reg(v, 8));
  timac_v9938_set_register(v, 8, 0x08);
  timac_v9938_set_register(v, 46, 0xC0);
  CHECK("R#46 stored", 0xC0, pico9918_debug_reg(v, 46));
  CHECK("no command started", 0, timac_v9938_command(v).op);
  const uint8_t edits[] = {0x5F, 1, 0xFF, 0x34, 1, 0x56, 2, 0x78, 0x9A, 1};
  const uint8_t reads[] = {0x5F, 1, 0, 0x34, 0xFF, 0x56, 0xFE, 0x78, 0x9A, 0xFF};
  const uint8_t s2      = timac_v9938_status(v, 2);
  for (uint8_t i = 0; i < 10; ++i) timac_v9938_set_status(v, i, edits[i]);
  for (uint8_t i = 0; i < 10; ++i) CHECK("status edit", i == 2 ? s2 : reads[i], timac_v9938_status(v, i));
  const uint8_t entry[] = {0x0F, 0x26};
  pico9918_debug_write(v, PICO9918_MAP_PRAM + 15 * 2, entry, 2);
  CHECK("palette edit", 0xF26, pico9918_debug_palette(v, 15) & 0xFFF);

  // IL and EO: twice the rows
  reg(v, 9, 0x8C);
  frame(v);
  CHECK("double rows", 480, rows);
  reg(v, 19, 200);
  CHECK("retrace lines with double rows", 480 - 424, beam(v).retrace);
  CHECK("line interrupts with double rows", 1, beam(v).hits);
  reg(v, 9, 0x80);
  frame(v);
  CHECK("retrace lines", 240 - 212, beam(v).retrace);
  CHECK("line interrupts", 1, beam(v).hits);

  // Any other chip drops the V9938
  pico9918_set_chip(v, PICO9918_CHIP_TMS9918A);
  pico9918_config_apply_now(v, true);
  pico9918_reset(v);
  CHECK("TMS9918A after it", 0, timac_v9938_active(v));

  printf(failures ? "%d failed\n" : "OK\n", failures);
  return failures != 0;
}
