# Interrupts and timer

These match MAME (`tms9901.cpp`, `ti99_4x.cpp`, `tms9928a.cpp`).
- **Interrupts are levels, not one-shot events.**
  - The VDP drives INT2 as `F bit && register 1 IE bit`. It re-checks the line at vblank, on status reads, on register 1 IE changes and on reset, and calls `TMS9901CRU.setInterruptLine` only when the line changes.
  - The 9901 latches INT1–15 and holds INTREQ while any unmasked line is asserted. It calls `TMS9900CPU.setInterruptRequest` only when INTREQ changes.
  - The CPU takes the interrupt at every instruction boundary while INTREQ is held and the ST mask is ≥ 1. The TI hardwires level 1, so the vector is always >0004. Taking it doesn't clear the request; the device must release the line (for example, the ISR reading VDP status).
  - The VDP interrupt comes once per frame: 60 times a second, or 50 with Settings > Video at 50 Hz (see `docs/console-vdp.md`).
  - Interrupt state in the 9901 is guarded by `interruptLock`, because the VDP thread sets lines.
  - Reading CRU bits 1 and 2 in interrupt mode returns the line state (active low).
- **Timer.**
  - A 14-bit decrementer counts down once every 64 CPU cycles. It's driven by `cru.advanceTimer(cycles:)` after each instruction, so it runs in emulated time, turbo mode included.
  - It always runs, wrapping from >3FFF. When it reaches 0 it reloads from the clock register, and raises the timer interrupt if the register is nonzero.
  - While the clock register is nonzero, the timer replaces INT3 for interrupts. CRU bit 3 still reads the keyboard.
  - Any write to mask bit 3 clears a pending timer interrupt.
- **Clock mode (bit 0 = 1).**
  - Bits 1–14 write the clock register (each write reloads the decrementer) and read the value latched on entering clock mode.
  - Bit 15 reads INTREQ* (active low). Writing 0 to it is the soft reset (RST2*): masks cleared, pins 16–31 back to power-on values, clock untouched.
  - These bits are handled before the mirrored-bit remap (11→27, 13→25, 14→24, 15→23), which applies only to interrupt mode.
  - Bits 16–31 stay accessible and don't change the mode.
- **IDLE.** The CPU keeps clocking, as in MAME, instead of blocking its thread.
  - The run loop calls `executeIdleStep()`, which spends 8 cycles on the absolute schedule and clocks the 9901 timer.
  - IDLE ends only when a reset, a LOAD, or an interrupt the ST mask allows is taken. A masked interrupt doesn't end it.
  - Pausing keeps the idle state. `step()` leaves it.
- **Known differences from MAME.**
  - A 9901 reset keeps the latched line states.
- **Reset.** The Reset button, Reset Console (⌘R) and inserting a cartridge all do a full system reset (`TMS9900CPU.resetSystem(prepare:)`), as the RESET line does on hardware and as MAME does: CPU, 9901, VDP, sound, speech and SAMS.
  - While running, the reset is applied on the CPU thread at the next instruction boundary. A module swap is passed as `prepare` and runs inside that same reset, so the CPU never executes the new cartridge from the old program's state.
  - Pending preparations are chained, so a quick Reset after loading a module doesn't drop the swap.
- **LOAD.** Emulator > LOAD Interrupt and the debugger's Load Int button call `TMS9900CPU.loadInterrupt()`, after a confirmation: BLWP through the vector at >FFFC, taken at the next instruction boundary (or at once while paused).
