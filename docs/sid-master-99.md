# SID Master 99

`TiMac/Emulator/SIDMaster99.swift`, with the chip from `Packages/ReSIDfp`.

## The card

The SID Master 99 (Marc Hull's circuit, Jim Fetzner's board, 2010) holds a MOS 6581 or CSG 8580 SID. TiMac follows MAME's `bus/ti99/peb/sidmaster.cpp` (Michael Zapf, LGPL-2.1+) without porting it:

- **No DSR, no CRU bits.** The card is selected at power-up and reset (`powerUp`). Any CRU access, read or write, at R12 >1000 or above deselects it; one below >1000 selects it again (`cruAccess`, called from `TMS9900CPU.readCRUBit`/`writeCRUBit`, and on a Geneve from `GeneveBoard`'s, with the bit address, so the test is `bit < 0x0800`). Going from selected to deselected resets the SID, as its RES pin does (`resetChip`): each voice's test bit, then registers >00–>18 cleared. Not reSIDfp's `reset()`, which also clears the analog filters, output stage and resampler, so the output jumped by its DC offset and popped at every disk access. Envelopes release at rate 0 (about 6 ms) instead of dropping to zero at once. The console's ISR and keyboard scan touch the 9901 constantly, so the card comes back right after a DSR call.
- **Writes only.** While selected, a write to >5800->5FFF goes to register `(address >> 1) & >1F` (`isMapped`, `write`). Reads aren't answered. The hook is in `MemoryBus.writeWord`, before the DSR write: the card sees the bus whichever DSR is on (in practice none is, since turning one on deselects the card).
- **Bytes.** The multiplexer writes a word as two bytes, odd then even, both to the same register, so a word write is two writes, low byte first. A byte write (MOVB) gives the card only the CPU's byte, not the read-before-write's other byte. Players write each register as a word with the byte in both halves (Commando, SID PLAY:99), so both orders give the same result.
- **Clock.** 17.734472 MHz / 18 = 985,248 Hz, a PAL C64's.

## Synthesis

- **reSIDfp.** `Packages/ReSIDfp` builds libresidfp (submodule at tag v1.3.0, GPL-2.0-or-later) as a C++ module with a C shim (`shim/residfp_shim.cpp`, `include/residfp_shim.h`). The two headers its configure makes are in `generated/`, written by `tools/update-residfp.sh`: run it after moving the submodule. The chip resamples with its sinc resampler to 48 kHz (`SIDMaster99.sampleRate`); `mixAudio` interpolates that up to the sound chip's 1.79 MHz device rate, as the MBX's speaker is.
- **Timing.** As `TMS9919Sound`: writes (and the deselect reset, a write with no register) are stamped with the host time on the CPU thread and queued under `writeLock`; the audio callback applies each at its time, 40 ms behind, clocking the chip up to it first (`clockChip(until:)`). The CPU thread never takes `synthLock`, except when 65,536 writes pile up because the device stalled. Lock order: `synthLock`, then `writeLock`.
- **Mix.** Gain 0.75 × master volume, added in `TMS9919Sound.audioCallback` after the MBX. Paused, `isMuted` (set with the other sources in `TMS9900CPU.setAudioMuted`) silences it while the chip keeps its timeline.
- **Voice mute/solo** (Sound Explorer): reSIDfp has no per-voice mute, so a muted voice's control register reaches the chip without its waveform bits (`writeChip`). Its oscillator runs on, so it still drives sync and ring modulation of the next voice. `chipRegisters` keeps the unmasked values to restore on unmute.
- **Chip switch.** `setChip` calls reSIDfp's `setChipModel` and replays registers >00->18.

## Settings, tools, states

- Settings > Emulator: `SIDMaster99Enabled` (default off) and `SIDMaster99Chip` (0 = 6581, 1 = 8580), applied at once (`docs/settings.md`).
- Sound Explorer **SID** tab and the log's SID entries (`docs/audio.md`). MCP `sound` (`docs/mcp.md`). Breakpoint kind `sidRegisterWrite` (raw value 24; `docs/breakpoints.md`).
- Saved states: exact through reSIDfp's `saveState`, which is tied to the library version (`docs/save-state.md`).

## Testing

`tests/sid-master-99/README.md`.
