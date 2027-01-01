# Cassette tapes

Two cassette decks, as in MAME `ti99_4x.cpp`: **CS1** plays and records, **CS2** only records. Tapes are `.wav` files in MAME's format.

## Wiring (`CassettePort.swift`)

The same on the TI-99/4, 4A and 4QI (MAME's `psi_input_4` and `psi_input_4a` both read CS1):

| 9901 pin | CRU bit | Use |
|---|---|---|
| P6 | 22 | CS1 motor |
| P7 | 23 | CS2 motor |
| P8 | 24 | Audio gate: does nothing, as in MAME |
| P9 | 25 | Tape output, to both decks |
| INT11/P11 | 27 (and 11) | CS1 input: `level > 0` (MAME `input() > 0`). The tape never raises INT11, as on the hardware |

- `TMS9901CRU.writeConsoleBit` passes bits 22–25 to `CassettePort.cruWrite`; `readConsoleBit` answers bit 27 from CS1, unless a program has written bit 27, which makes P11 an output until a reset, as in MAME (`docs/interrupts.md`).
- GROM's power-up code writes 1 to bits 22 and 23 (a GPL I/O instruction; the ROM executes the LDCR at >0606), so both motors are on from power-up until the first cassette operation, as on the hardware (MAME's motor also starts enabled). The DSR turns the motor off at its first prompt.
- A system reset turns both motors off.
- Emulated time: `MemoryBus.advancePeripherals` calls `CassettePort.advance(cycles:)`; seconds = cycles / 3 000 000. Every ~10 000 cycles the count is published under a lock for the audio thread and the UI (`CassettePort.now`).

## Decks (`Cassette.swift`)

`CassetteDrive` follows MAME's `cassette_image_device`:
- The tape moves only while the transport is in Play or Record **and** the motor is on. `update(now)` runs on every input read, output change, motor change, transport change and seek.
- Play reads channel 0's sample at the position; at the end the transport goes to Stop.
- Record fills channel 0 from the last position to now with the TI's level (±32767) and grows the tape (other channels get zeros). The level is recorded only when it changes in Record (MAME `output`).
- A read-only file can't be put in Record.

Insert state: every tape starts Stopped at 0:00, as in a real deck; press Play or Record when the TI asks ("PRESS CASSETTE PLAY CS1"). GROM's power-up code turns both motors on (the GPL I/O instruction runs an LDCR at >0606: CRU 22 and 23 = 1, 24 = 0), so a tape left in Play or Record runs from the title screen until the first cassette operation turns the motor off, as on the hardware.

## WAV format (`WAVFile`)

- Read (MAME `wavfile_process`): RIFF/WAVE, PCM only; 8-bit unsigned, 16-bit or 32-bit; any rate and channel count; `rate × bits × channels / 8` must equal the bytes per second; other chunks are skipped. 8-bit samples become `(b − 128) << 8`, and 32-bit samples keep their high word.
- Write (MAME `wavfile_save`): a 44-byte header and 16-bit PCM at the tape's own rate and channel count.
- A blank tape is 44.1 kHz, mono, 16-bit (MAME's `cassimg.cpp` default), written as an empty file when it's created.

## Zipped tapes

`TapeDecksModel.readTape` also takes a `.zip` with one `.wav` in it, in any folder (`ZipArchive`; the Finder's `__MACOSX/._*.wav` entries are skipped). None, or more than one, is an error. The deck shows the zip's name and is read-only, so nothing is ever written to the zip. CS2 only records, so it takes no zips (`canInsert`): its Insert Tape… panel, Insert Recent and the question for an opened file leave them out, and `insertTape` refuses one (a bookmark from a setup saved before this). Every `.zip` opened from Finder or the MCP server's `open` is taken as a tape, since the app opens no other zips that way.

## Saving

A recording is written back when it stops (Stop, or the TI turns the motor off in Record), on eject, and at quit (`flushAll`, which also takes a recording still running). `TapeDecksModel.refresh` sees `needsSave` on the display-link tick and takes the tape at an instruction boundary. A serial queue then writes it with `FileHandle` (truncate, then write), as disk images are written.

## Speed

The bits are timed by the 9901's timer, which counts CPU cycles as the tape does, so they come out right at any Emulator > Speed. The silence `SAVE` records before them isn't: GPL at >1566 waits for >8379, the VDP interrupt count, to pass 60, 11 times over, about 11 s of real time. At Maximum that was 100 s of tape, and `CHECK` gave up with NO DATA FOUND.

Loading has the same trouble: at Maximum a tape with a short leader (4.5 s in many converted ones) hung at READING, while the same file loaded at Normal.

So the CPU runs at normal speed while a deck in Play or Record has its motor on (`CassettePort.isTapeRunning`, checked every 10,000 cycles; `SettingsModel.setCPUSpeed` applies it), pasting's turbo included. The setting itself doesn't change. A tape in Play that has reached its end no longer counts, even before the next input read puts the deck in Stop.

## Audio

The tape is mixed into the sound chip's SDL device, sampled at its rate of about 1.79 MHz (see `docs/audio.md` for why there's only one device).
- What it plays: Play and Record, from CS1 and CS2, at 0.25 × master volume (MAME routes CS1 at 0.25). It's silent while paused (`isMuted`). Record plays at a further 0.2: the TI writes a full-scale square wave, while real tapes average about 30% of full scale.
- Settings > Emulator > Play Cassette Audio (`CassetteAudioEnabled`, on by default) turns it off.
- Each deck's audio cursor runs at real time about 50 ms behind the tape and jumps to it when it drifts more than 100 ms (a seek, motor start, turbo). In Record, the tape past the last update still holds the old audio, so the cursor plays the level the head is writing there instead: you hear what is recorded, not what it replaces.
- The position slider's scrub plays 80 ms from the new position, even with the tape stopped.

## UI

- **Tapes menu** (`TapeCommands`): for CS1 and CS2, the tape name and its state and position (e.g. "Playing — 0:42 / 1:45"), plus:
  - Play (CS1 only), Record, Stop;
  - Rewind to Start, Rewind 30 Seconds, Fast Forward 30 Seconds (MAME's tape-control steps);
  - Insert Tape…, Insert Recent (`RecentFiles`, see `docs/disks.md`), Insert Blank Tape…, Eject, Show in Finder.
- **Title bar cassettes** (`TapeMenuLights`), first of the emulator window's title bar lights (see **Title bar lights** in `docs/disks.md`):
  - colors: green in Play, red in Record, plain when stopped, dimmed with no tape;
  - the reels turn while the tape moves;
  - its menu has the same controls, plus a position slider per deck. Dragging the slider seeks and plays scrubbed audio. While the menu is open, a timer in the common run-loop modes keeps the slider and status line current.
- Tapes are remembered with security-scoped bookmarks (`CassetteBookmark1`/`2`) and restored at launch, stopped like any inserted tape. A file already in the other deck is ejected from it (and a recording written back) before it is read.
- A `.wav` or `.zip` opened from Finder or with `open -a TiMac tape.wav` asks for CS1 or CS2 (a `.zip`: CS1 only). Under automation it goes to CS1, or a `.wav` to CS2 when CS1 is full. `Info.plist` declares WAV and ZIP with rank Alternate.
- The Automation State panel shows both decks.

## TIPI

The console's cassette DSR is in GROM. A TIPI answers `CS1` only while CS1 is mapped in its configuration; otherwise `OLD CS1`/`SAVE CS1` reach the decks here.

## Tested
Turbo off, MAME's "Oldies But Goodies" example tapes (16-bit stereo, 44.1 kHz, TI BASIC programs):
- TI-99/4A: `OLD CS1` of Biorhythm gives DATA OK; `LIST` shows the program.
- TI-99/4A: `SAVE CS2` to a blank tape, then that file in CS1 with `OLD CS1`: DATA OK, same listing.
- TI-99/4QI and TI-99/4: `OLD CS1` of Number: DATA OK.
- At Maximum and at 8×, on a TI-99/4A: `SAVE CS1` to a blank tape takes 18 s, `CHECK` and `OLD CS1` give DATA OK, and the program runs.
- At Maximum, on a TI-99/4A: `OLD CS1` of a zipped tape with a 4.5 s leader gives DATA OK, and the CPU is back at Maximum when the motor stops, or at the end of a tape left in Play at the title screen.
- Restored and inserted tapes stay Stopped at 0:00 through power-up; a file inserted in one deck is ejected from the other first.
- A standalone `swiftc -Onone` self-check of `Cassette.swift`: WAV round trip (8/16/32-bit, mono and stereo), rejects non-PCM and a bad byte rate, a 400-bit record then play matches, Play stops at the end.
- Checked by hand: the menu bar cassettes' colors and turning reels, and the slider's scrubbed audio.
