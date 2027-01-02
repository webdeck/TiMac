# Milton Bradley MBX

The MBX Expansion System on the joystick port: a 64-key keypad, two three-axis joysticks, speech and voice recognition. It's a computer of its own, so TiMac runs its real 8K firmware. Nothing here comes from MAME, which has neither the MBX nor the SP1000.

It can't be plugged in on a Geneve 9640 (`JoystickPortDevice.fitsConsole`); the saved choice comes back with a TI.

Sources (git-ignored, in `library/manuals/HARDWARE/MBX/mbx`): the ROM dump, board photos, the SP1000 data sheet (DS50001C), the Lis'ner 1000 manual, Barry Boone's library for the TI side, the game manuals, and `ready.mp3`, a recording of an MBX saying "Ready" at power-up.

## Files

| File | What |
|---|---|
| `MBX.swift` | `JoystickPortDevice` (the port's picker), `MBX` (attach, clock, keys, sticks, audio queue), `MBXMicrophone` |
| `MBXConsole.swift` | The board: RAM, PIA, ADC, bus, TI link, saved state. Not `MBXBoard`, which is the cartridges' PCB |
| `M6809CPU.swift` | 6809 |
| `SP1000.swift` | General Instrument SP1000: synthesizer, analyzer, timers |
| `MBXKeypadView.swift` | The keypad window (⌥⌘K). It follows `MBX.overlayBookmarkKey`, which the library (`docs/library.md`), favorites and saved states also set |
| `M6809Disassembler.swift` | Reads bytes through a closure, so peeks don't disturb the board |
| `MBXLinkLog.swift` | The decoded TI link (10,000 entries) |
| `MBXViewModel.swift`, `MBXView.swift` | The explorer window (⌥⇧⌘K) |

The ROM is `mbx_MM52664MBX-N_ROM.bin`, loose in the ROMs folder. Without it the picker doesn't list the MBX. Its bytes add up to 0, as its self-test requires.

## Board

- HD68A09 at 1.5 MHz (6 MHz resonator): one cycle per two TI cycles, so it runs in step from `MemoryBus.advancePeripherals`.
- >3800–>47FF RAM, >6000 ADC result, >8000+channel ADC start, >A600–>A603 68A21 PIA, >C000–>C003 SP1000, >E000–>FFFF ROM.
- ADC0809 channels 4–7: left stick Y, X, knob, buttons; 0–3 the right stick. The buttons are a resistor ladder (firmware table >E584).
- The self-test's result is at >3879, 0 when it passed.

## TI link

- PIA PA6 low = the TI selects joystick 1, PA7 low = joystick 2. PB0–PB3 drive fire, left, right and down. CA2 low connects the port to the TI; high scans the keypad.
- The TI and MBX exchange bits by toggling the two select lines. A joystick 1 select while the port is closed interrupts the 6809. **Inferred** from the firmware: the interrupt is a latch, cleared when the port opens.
- **Console reset** (Reset Console, or opening a cartridge) drives both select lines low (`MBX.consoleReset`), as switching the console off does, until the TI next selects a column. If that cuts off a byte, the firmware sees it (>E32B) and starts over at >E079 without clearing its words. Without it, opening Superfly during Baseball could leave each side waiting for the other: a blank screen that another cartridge didn't cure.
- **Keypad rate.** The firmware reports the keypad only once in the number of polls the game sets (>384D: 32 in Honey Hunt, 64 in Championship Baseball, at 60 polls a second), and a key released before that is lost. `MBX.pressKey` reads >384D and holds a click that long.

### Link protocol

Commands and their codes match Barry Boone's library, checked against the firmware's Huffman tree at >E16F.

- **TI to MBX:** a variable-length code, then the command's bit fields: 1 Set Up Keypad, 2 Set Up Joysticks, 3 Set Game, 4 Set Talker, 5 Allocate Templates, 6 Clear Templates, 7 Define Word Group, 8 Listen, 9 Stop Listening, 10 Train, 11 Match, 12 Clear Word, 13 Start Speech Decode, 14 Speak From MBX Memory, 15 Stop Speech, 16 Speech Data, 17 Start Speech Data, 18 Read Memory, 19 Write Memory, 20 Call Routine, 21 Identify, 22 Initialize, 23 (unnamed), 24 (unnamed), 25 Set Cluster Count, 26 Match (Variant), 27 Report Match, 28 Toggle Microphone. 0 ends the list and isn't logged.
- **MBX to TI:** a byte with the answer's number in bits 0–3 and a flag in bit 4, then data: keypad 1 byte (2 if >3833 isn't 0), joysticks the count at >3873, game 1, talker 1 and match 2 (none with the flag), memory the count from Read Memory, match details 5, the rest none.

`MBXLinkLog` doesn't decode the lines. It watches the 6809 pass places in the firmware (`MBXLinkLog.Firmware`), so bit boundaries and direction are never guessed, but it only works with this one known ROM.

**Idle reports** (Ignore Idle Reports, on by default) are dropped before they reach the buffer. A joystick report carries one or more ADC channels in rotation without naming them, and >00 is no buttons on one but fully left on another. So the log notes the channel where the firmware queues the byte (>E52D, at the address in >3809) and looks it up by that address when the byte is sent. Idle: sticks at >7E–>82, buttons 0, a knob unchanged since its last report.

## MBX Explorer

- **Stepping.** One TI instruction can cover several of the 6809's, so `MBXConsole.run` can stop partway and keep the rest of its `budget` for the resume. `TMS9900CPU.stepMBX` uses up that budget before it moves the TI, which is at most one instruction ahead.
- **Step Over** (JSR, BSR, LBSR, SWI) runs until the PC is the return address with S back where it was.
- **Edits** go to RAM and registers only, while paused. Addresses up to >47FF are the stack, so test pokes belong elsewhere (>3FFF is free).
- **Scope:** the SP1000 keeps its last 4,096 samples only while the window is open.
- **Breakpoints:** see `docs/breakpoints.md`.

## SP1000

Registers, timers and sample rate follow the data sheet (3.579545 MHz / ((28 + n) × 10) for synthesis, × 8 for recognition). The rest, marked **Inferred** in `SP1000.swift` unless measured:

- **Measured on `ready.mp3`:** a timer lasts its value plus one sample (15.6% of the signal unexplained, against 22% or more for the neighboring periods); the voiced 1 waveform (least squares against the firmware's frames, so it includes some of the MBX's speaker); the output filter (a sixth-order Chebyshev low-pass, 1 dB ripple, 3.3 kHz). The emulator's READY correlates 0.92 with the recording, once aligned for that MBX's clock, 0.9% fast.
- **Inferred:** voiced 2 to 5 (all-pass versions of voiced 1), the noise source, the coefficients' format (9-bit two's complement; the opposite sign gives the wrong formants), the analyzer (a gradient lattice), and the automatic gain. Recognition compares words with templates from the same analyzer, so it has to be consistent, not exact.

## Microphone

Off by default, so macOS doesn't ask for permission until it's turned on (keypad window, `MBXMicrophone`). The MCP `say` action puts the Mac's synthesized speech into the analyzer without the microphone. Live sound keeps only 0.1 s waiting, so it cuts those words off: turn the microphone off first (`mbx` `set` `microphone` false, which changes TiMac's setting, not the Mac's).

## Controllers

`GameControllerJoysticks.moveMBXStick`: left thumbstick = stick, right thumbstick = knob (the direction it points, kept when released: the knob's range is a full turn, and Superfly faces down at 0 and 1, left at ¼, up at ½, right at ¾), and by default A, shoulders and triggers = trigger, X, Y, B = buttons 1, 2, 3 (`mbxButtonActions`, Settings > Joysticks; a button can also press a Mac key). The keyboard's joystick keys and the d-pad move the stick fully. The MBX samples them all the time, so `makeInput` reads them with `peek`; otherwise `KeyboardMatrix` takes it for software scanning the joysticks and E/S/D/X, Q, I/J/K/M, Y and the arrows never type. So with the MBX attached those keys always do both.

## Cartridges

MBX cartridges need the `mbx` board (`CartridgeBoards.swift`): 16K of ROM and 1K of RAM in a `ram_socket`. Older `.rpk` files often have only the first 8K of ROM, a `standard` board, or no RAM socket. They hang after the menu, with the title screen's beep left on. FinalGROM 99 images (`.bin`) have no RAM either: Championship Baseball (`phm3148`) and Terry Turtle's Adventure (`phm3154`) go blank after GO. The converted Honey Hunt and Soundtrack Trolley images work.

## Not done

- **Garbled titles with the MBX plugged in:** the 1985 GROM conversions ("DISK VERSION BY JNB") of Superfly, Space Bandits, Sewermania and Meteor Belt (fine unplugged). Their routine that sets the VDP address (Superfly >B236) runs LIMI 2, LIMI 0 before the data is written, and their MBX interrupt routine (>EB2E) writes VRAM >3B80 on every poll (>E8C2, >F044), so the interrupted block lands at >3B82. The conversions of Honey Hunt, Bigfoot and Soundtrack Trolley open the interrupt window in a separate routine and are fine. The original dumps (MAME `phm3149` to `phm3153`, `phm3156`, `phm3157`) are right, so use those. Moving the window ahead of the address isn't enough: the delay and key scan routines jump into its tail (>B216, >B22C), and R0 there can hold a value that writes a VDP register.
- The converted Superfly also ignores GO on its RECORD VOICE COMMANDS screen; the original doesn't.
- **Microphone prompt at first launch:** when the default output device also has an input (a USB audio device), SDL's AudioQueue start blocks in `AudioDeviceCreateIOProcID` until the user answers macOS's microphone prompt, with the MBX out and its microphone off. Seen in 1.3 with renamed copies of the app (a new bundle ID asks again). A HAL output unit asks too. Don't Allow leaves sound working. `NSMicrophoneUsageDescription` is worded for this; avoiding the prompt probably needs the microphone in a separate helper app.
