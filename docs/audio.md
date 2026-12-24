# Audio

The CPU-timing rule for the sound chip is in CLAUDE.md (**Threads and timing**).

## Sound and speech output

- **One SDL device.** `TMS9919Sound` opens the only audio device: about 1.79 MHz, stereo, 1024-sample buffers. Its callback synthesizes the sound chip (and the FORTi card's four, `docs/forti.md`), then adds speech (`TMS5220Speech.mixAudio`), the tapes (`CassettePort.mixAudio`), the MBX and the SID Master 99 (`SIDMaster99.mixAudio`, gain 0.75 × master volume; see `docs/sid-master-99.md`), clamping the sum. Every source but the FORTi and CDs is mono and plays on both sides; CDs on the SCSI card (`WHTSCSI.mixAudio`, 44.1 kHz, same gain as the SID, silent while the CPU is paused) are added last, straight into the stereo output; the FORTi's chips 1+3 add to the left and 2+4 to the right (`fortiLeft`/`fortiRight`).
  - Don't give speech or the tape their own devices again. SDL's CoreAudio backend gives each device its own AudioQueue thread, and with three of them enqueueing at once, AudioToolbox's XPC bridge crashed the app with "BUG IN CLIENT OF LIBDISPATCH: dispatch_sync called on queue already owned by current thread" (seen while paused, macOS 27.2). Opening the tape device at the first `resume()` also stalled the sound chip's queue for 40–60 ms.
  - Keep buffers large. SDL 2.26 queues at least 15 ms of buffers whatever their size, so small buffers add no responsiveness, only AudioQueue enqueues: 16 samples meant about 112,000 a second.
- **Write timing.** Sound chip writes are stamped with the host time and applied at the matching sample, 40 ms behind (`writeDelayNS`); the playback clock resyncs when it drifts further than that. Applied when the callback ran instead, a burst of callbacks (SDL fills 15+ ms at once) collapsed sample playback (thousands of volume writes a second, as in the Gigacart videos) into a few values. The CPU only takes `writeLock` to queue a write, never the synthesis lock.
- **Ultrasonic tones** (period ≤ 5, above about 22 kHz, including period 1) hold their output high, as the chip's period 1 does. TI sample playback sets tone 1 to period 1 and writes the samples as its volume; held low, as before, it was silent.
- **Speech** is synthesized at 8 kHz, 64 samples at a time as the mix uses them up, and linearly interpolated to the device rate, so the FIFO and status bits drain in real time. Mixed at a gain of 0.5 × master volume. MAME mixes speech at 0.50 against the sound chip at 0.75, so speech is meant to be the louder of the two. Speech runs only with a ROM loaded, and even at zero volume.
- **Cassette tapes** play and record on CS1 and CS2 at 0.25 × master volume, sampled straight at the device rate; off with Settings > Emulator > Play Cassette Audio. See `docs/cassette.md`.
- **Paused** (including a breakpoint stop) is silent until resume; single-step stays silent. The CPU's run thread sets `isMuted` on all three on exit and clears it in `resume()`. The device keeps running: the sound chip zeroes its channels, so the Settings volume preview still plays, and speech and tape are skipped, so speech continues where it stopped.

## Sound Explorer

- **Shadow registers.** `TMS9919Sound.writeByte` decodes each byte at once into `shadowRegisters`/`shadowLatch` (under `writeLock`, with the same `decode` as `applyWrite`) and returns the register and its new value. So the explorer, the MCP `sound` tool, the write log and sound breakpoints all see the CPU's time, 40 ms ahead of what plays. `reset()` and `restore(_:)` set the shadow from the registers.
- **Edits.** `writeRegister` writes the bytes a program would (a latch byte, then a data byte for a tone period) through `writeByte`, so they're queued, heard and logged. The window edits only while paused: a focused field commits the text it shows, and while running that text goes stale (a field left on open zeroed tone 1 before). An unchanged value writes nothing.
- **Mute/solo.** `outputEnabled` drops a channel from the mix only. The chip runs on, and the scope's channel traces still show it. It isn't saved.
- **Scope.** `synthesize` stores each channel's level (`channelVolume` when its bit is high) at every chip clock tick (about 223.7 kHz) into a ring of 8192 (about 37 ms), only while not muted, so it freezes when paused. It's audio time: about 40 ms behind the channel strip. The view model takes the newest 2048 ticks that start on a rising edge, and adds a mix of the audible channels. With the SID Master 99 on, a SID row follows: `SIDMaster99.clockChip` keeps the chip's 48 kHz output (before the volume) in a ring of 4096, only while not muted; the view model takes the newest 440 samples (the same 9 ms) from an upward zero crossing and scales the trace to its peak (at least 2048). The SID's output is AC-coupled, so zero is in the middle.
- **Layout.** The latch marker and the frequency and dB texts have fixed widths, so the columns don't shift as values change.
- **SID tab.** `SoundView` lists it only while the card is on; `SoundViewModel.refresh` moves a selected SID tab to Scope when the card goes off. `SoundViewModel` reads `SIDMaster99.shadowSnapshot` and `voice3Readback` only while the tab shows. Its mute/solo is `SIDMaster99.setVoiceEnabled`: see `docs/sid-master-99.md`. Its log entries carry `SoundLog.Entry.chip` `.sid`; the Channel picker's SID choice is `SoundViewModel.sidLogChannel`.
- **FORTi tab.** Also listed only while the card is on, with the same fallback to Scope. One `SoundGenerator` per chip (chips 1–4 of `TMS9919Sound`); the tab reads `shadowSnapshot(chip:)` and `scopeSnapshot(chip:)` only while it shows, mute/solo is `setOutputEnabled(_:chip:)`, edits `writeRegister(_:_:chip:)`. The grid is in a scroll view (16 rows). Log entries carry `.forti` and the chip mask; the Channel picker's FORTi choice is `SoundViewModel.fortiLogChannel`. See `docs/forti.md`.

## Speech Explorer

- **Snapshot.** `TMS5220Speech.snapshot()` copies, under the chip's lock, the status bits, the mode, `vsmAddress`, the FIFO in order, the pending command, and the frame being applied (`newFrame…` indices and their table values). `speakStartAddress` is set by Speak and cleared by Speak External and reset, so the window can name the phrase.
- **Write results.** `writeByte` returns a `SpeechWrite` along with the wait cycles: `.command(code, value, readByte)` or `.externalByte`. `MemoryBus` passes it to the breakpoint and to `SpeechLog`. Command text is built outside `SpeechLog`'s lock, because the word lookup takes the chip's lock, and the chip holds its lock while logging frames.
- **Frames.** `recordFrame()` runs after each `parseFrame()` (audio thread, under the lock). It adds energy and pitch to a 200-frame history and logs the frame type: voiced, unvoiced, silence, stop, repeat, or FIFO empty.
- **Scope.** `nextSample` copies each 8 kHz sample into a 4096-sample ring before the volume is applied. `mixAudio` isn't called while paused, so the ring freezes.
- **Mute.** `isOutputMuted` skips adding speech to the mix. Synthesis continues, so the FIFO and the status bits drain as before.
- **Vocabulary.** The ROM, put back into CPU bit order, holds a binary tree rooted at >0001. Each node is a length byte, the word, the lower and higher node addresses, an unused byte, then the speech address and length. MAME's `ti99_speech` set has 373 words. Some share an address (0 and ZERO at >13C3), so `words(at:)` joins them with " / ". The walk is depth-limited and skips nodes it has already visited. It's rebuilt in `loadROM()`.
- **Speak.** `speak(address:)` runs, under the lock, the bytes the TI sends: four Load Address nibbles, low nibble first, a fifth (0) for the chip select, then Speak (>50). It runs only while running, present and idle. Its writes go to the log as Explorer entries.
- XB's `CALL SAY` needs `#` around a phrase with spaces (`#TEXAS INSTRUMENTS#`). Without them, XB spells the letters out. A `CALL SAY` loop scans the keyboard 0 times a second, so FCTN-4 can't break it: use `reset`.

## Speech synthesizer notes

- **Ports.** `MemoryBus` reads speech at >9000 and writes at >9400.
- **ROM bit order.**
  - The speech ROM shifts bits out LSB first, and the TMS5200 assembles them MSB first. So the CPU reads the ID byte >AA from a stored >55.
  - Dumps saved in CPU-visible bit order (first byte >AA) are bit-reversed on load.
  - If `ti99_speech.zip` isn't in the BIOS folder, or speech is disabled in Settings, the console sees no synthesizer.
- **Full FIFO.** A write to a full Speak External FIFO waits up to 250 ms. The wait is returned as CPU wait cycles. At 50 ms, a silence frame after a repeat could outlast it: the dropped byte garbled the rest of the phrase (Terminal Emulator II's `SPEECH`).
- **Reset.** `TMS9900CPU.resetInternal()` resets speech. The console's start-up code also sends the speech Reset command (>70).
