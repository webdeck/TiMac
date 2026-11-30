# Audio

The CPU-timing rule for the sound chip is in CLAUDE.md (**Threads and timing**).

## Sound and speech output

- Speech has its own SDL device: 8 kHz, 64-sample buffers, synthesized in its callback, so the FIFO and status bits drain in real time.
- Cassette tapes have a third SDL device (44.1 kHz, 1024 samples): Play and Record on CS1 and CS2 at 0.25 × master volume, off with Settings > Emulator > Play Cassette Audio. It pauses with the others. See `docs/cassette.md`.
- Both use `TMS9919Sound`'s master volume. Speech is mixed at a gain of 0.5. MAME mixes speech at 0.50 against the sound chip at 0.75, so speech is meant to be the louder of the two.
- Paused (including a breakpoint stop) is silent until resume; single-step stays silent. The CPU's run thread sets `isMuted` on exit and clears it in `resume()`. The sound chip zeroes its channels but keeps running, so the Settings volume preview still plays. Speech pauses its SDL device, so the FIFO and status bits freeze and speech continues where it stopped.

## Speech synthesizer notes

- **Ports.** `MemoryBus` reads speech at >9000 and writes at >9400.
- **ROM bit order.**
  - The speech ROM shifts bits out LSB first, and the TMS5200 assembles them MSB first. So the CPU reads the ID byte >AA from a stored >55.
  - Dumps saved in CPU-visible bit order (first byte >AA) are bit-reversed on load.
  - If `ti99_speech.zip` isn't in the BIOS folder, or speech is disabled in Settings, the console sees no synthesizer.
- **Full FIFO.** A write to a full Speak External FIFO waits up to 50 ms. The wait is returned as CPU wait cycles.
- **Reset.** `TMS9900CPU.resetInternal()` resets speech. The console's start-up code also sends the speech Reset command (>70).
