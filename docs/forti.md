# FORTi sound card

`TiMac/Emulator/FORTi.swift`; the chips are `TMS9919Sound`'s generators 1–4.

## The card

Four TMS9919 (SN94624) sound chips on the PEB. TiMac follows MAME's `bus/ti99/peb/forti.cpp` (Michael Zapf, LGPL-2.1+) without porting it:

- **Decoding.** Writes only, no DSR, no CRU bits. A byte write whose address has `(addr & >FC01) == >8400` reaches every chip whose bit is set: >0002 chip 1, >0004 chip 2, >0008 chip 3, >0010 chip 4. So >8406 writes chips 1 and 2 at once, and >841A chips 1, 3 and 4 (`FORTi.chips(for:)` is `addr & >1E`). The hook is in `MemoryBus.mappedWrite` (`case 0x8400`), after the console chip's write.
- **Console chip.** The console decodes all of >8400–>87FF, so it plays every FORTi write too. Kept, as on hardware.
- **Timing.** Each chip is clocked at 3.579545 MHz / 8, the same as the console's. READY is a wired-AND of the four, so a parallel write waits as long as a single one: the console write's existing 28 cycles cover it.
- **Stereo.** Chips 1 and 3 play on the left, 2 and 4 on the right, each at the console chip's level, as MAME's 0.75 routes.

## Implementation

- **One timeline.** `SoundGenerator` (in `TMS9919Sound.swift`) holds one chip's registers, counters, noise shifter, mute/solo, scope and shadow registers. `TMS9919Sound` owns five: 0 is the console's, 1–4 the card's. Each queued write carries a chip mask (bit n = chip n), so all five share the 40 ms write delay and the per-sample clock. The card's chips are clocked only while it is on (`setFORTiActive`, which also resets them).
- **Stereo device.** The SDL device is now two channels. Every other source (console chip, speech, tape, MBX, SID) still mixes into the mono `mixBuffer`, played on both sides. While the card is on, `fortiLeft`/`fortiRight` are added per side and clamped.
- **Breakpoints and log.** One FORTi write is one queue entry, one log entry (`SoundLog.Entry.chip` `.forti`, `fortiChips` the mask) and one `fortiRegisterWrite` check (kind 25), decoded with the lowest selected chip's latch. Players write parallel chips in step, so their latches agree.

## Settings, tools, states

- Settings > Emulator: **FORTi Sound Card** (`FORTiEnabled`, default off), applied at once (`FORTi.reloadSettings`, also from `applySavedSettings`).
- Sound Explorer **FORTi** tab: shown only while the card is on. Each chip's channels (period, attenuation, latch marker), mute/solo per channel, and a scope trace per channel. Editable while paused. The log's Channel picker has a FORTi choice (`SoundViewModel.fortiLogChannel`).
- MCP `sound`: `forti` with `enabled`; `state` adds the four chips; `set` with `chip` `forti` and `forti_chip` 1–4 (`docs/mcp.md`).
- Saved states: `EmulatorSnapshot.forti`, four `TMS9919Sound.SavedState`s, only while the card is on (`docs/save-state.md`).

## Testing

`tests/forti/README.md`. The test disk's TI Forth reads its blocks with level-2 sector calls, which a TIPI at CRU >1000 answers first (see `docs/tipi.md`): turn the TIPI off or move it above >1100.
