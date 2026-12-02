# Audio

The CPU-timing rule for the sound chip is in CLAUDE.md (**Threads and timing**).

## Sound and speech output

- **One SDL device.** `TMS9919Sound` opens the only audio device: about 1.79 MHz, mono, 1024-sample buffers. Its callback synthesizes the sound chip, then adds speech (`TMS5220Speech.mixAudio`) and the tapes (`CassettePort.mixAudio`), clamping the sum.
  - Don't give speech or the tape their own devices again. SDL's CoreAudio backend gives each device its own AudioQueue thread, and with three of them enqueueing at once, AudioToolbox's XPC bridge crashed the app with "BUG IN CLIENT OF LIBDISPATCH: dispatch_sync called on queue already owned by current thread" (seen while paused, macOS 27.2). Opening the tape device at the first `resume()` also stalled the sound chip's queue for 40–60 ms.
  - Keep buffers large. SDL 2.26 queues at least 15 ms of buffers whatever their size, so small buffers add no responsiveness, only AudioQueue enqueues: 16 samples meant about 112,000 a second.
- **Write timing.** Sound chip writes are stamped with the host time and applied at the matching sample, 40 ms behind (`writeDelayNS`); the playback clock resyncs when it drifts further than that. Applied when the callback ran instead, a burst of callbacks (SDL fills 15+ ms at once) collapsed sample playback (thousands of volume writes a second, as in the Gigacart videos) into a few values. The CPU only takes `writeLock` to queue a write, never the synthesis lock.
- **Ultrasonic tones** (period ≤ 5, above about 22 kHz, including period 1) hold their output high, as the chip's period 1 does. TI sample playback sets tone 1 to period 1 and writes the samples as its volume; held low, as before, it was silent.
- **Speech** is synthesized at 8 kHz, 64 samples at a time as the mix uses them up, and linearly interpolated to the device rate, so the FIFO and status bits drain in real time. Mixed at a gain of 0.5 × master volume. MAME mixes speech at 0.50 against the sound chip at 0.75, so speech is meant to be the louder of the two. Speech runs only with a ROM loaded, and even at zero volume.
- **Cassette tapes** play and record on CS1 and CS2 at 0.25 × master volume, sampled straight at the device rate; off with Settings > Emulator > Play Cassette Audio. See `docs/cassette.md`.
- **Paused** (including a breakpoint stop) is silent until resume; single-step stays silent. The CPU's run thread sets `isMuted` on all three on exit and clears it in `resume()`. The device keeps running: the sound chip zeroes its channels, so the Settings volume preview still plays, and speech and tape are skipped, so speech continues where it stopped.

## Speech synthesizer notes

- **Ports.** `MemoryBus` reads speech at >9000 and writes at >9400.
- **ROM bit order.**
  - The speech ROM shifts bits out LSB first, and the TMS5200 assembles them MSB first. So the CPU reads the ID byte >AA from a stored >55.
  - Dumps saved in CPU-visible bit order (first byte >AA) are bit-reversed on load.
  - If `ti99_speech.zip` isn't in the BIOS folder, or speech is disabled in Settings, the console sees no synthesizer.
- **Full FIFO.** A write to a full Speak External FIFO waits up to 50 ms. The wait is returned as CPU wait cycles.
- **Reset.** `TMS9900CPU.resetInternal()` resets speech. The console's start-up code also sends the speech Reset command (>70).
