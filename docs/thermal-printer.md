# Thermal Printer (PHP1900)

The TI Thermal Printer is a sidecar on the console's I/O port. TiMac's model is a port of MAME's `src/devices/bus/ti99/sidecar/thermal.cpp` (LGPL-2.1+, Michael Zapf, May 2026, first in MAME 0.289), with the paper stepper from `machine/steppers.cpp` and `machine/bitmap_printer.cpp` (BSD-3-Clause).

| File | What |
|---|---|
| `Emulator/ThermalPrinter.swift` | A `DSRMemoryPool` at CRU >1800: the DSR ROM, the four LS259 latches, the heat monoflop, the paper stepper, the feed button |
| `Emulator/ThermalPaper.swift` | The paper roll (`ThermalPaper.shared`), jobs, pages, and the saved output (`ThermalPrinterOutput`) |
| `Models/ThermalPrinterViewModel.swift`, `Views/ThermalPrinterView.swift` | Window > Thermal Printer |
| `MCPThermalTool.swift` | The `thermal` MCP tool |

## Hardware

- **ROM:** `thermal.u12` in `ti99_thermal.zip`, 4K, answering all of >4000–5FFF (it's mirrored at >5000, as MAME's `readz`) while U5 Q0 (CRU bit 0) selects the card.
- **CRU writes,** >1800–183E, one LS259 per 8 bits:
  - **U5 (bits 0–7):** Q0 is the ROM, Q1 triggers the heat monoflop, Q2–Q5 drive the paper stepper, Q6–Q7 are dots 0–1. Any write to bit 5 runs `lineFeed()`.
  - **U4 (8–15):** dots 2–9.
  - **U7 (16–23):** columns 0–7.
  - **U6 (24–31):** columns 8–15. Any write to bit 31 runs `writeLine()`.
- **CRU reads** anywhere in >1800–18FE return 0 while the feed button is held; otherwise nothing answers (`nil`), as MAME's "Z".
- **Heat monoflop:** a 74122 (10k, 4.7 µF), 14.08 ms by MAME's 74123 formula.
  - A rising edge on U5 Q1 (re)triggers it.
  - While it's off, U6 and U7 are held cleared and writes to them are ignored, so no dots burn.
  - It runs on an `EmulatedTimer`, clocked by `advance(cycles:)` from `MemoryBus.advancePeripherals`.
- **Burning:** for each active column `col` (0–15) and dot (0–9), the pixel at x = `7 * physcol + dot % 5 + 12` on the current row, where `physcol` is `31 - col` for dots 5–9 and `15 - col` for dots 0–4. That gives two heads of 16 columns × 5 dots, with a blank column on each side of a character: 32 characters across.
- **Paper stepper:** the pattern is U5 Q2–Q5 bit-reversed (MAME's `bitswap<4>(…, 0, 1, 2, 3)`), through the standard drive table (2, 6, 4, 5, 1, 9, 8, A; 3 and C by the previous phase).
  - The phase difference is wrapped into ±4 and added to `stepPosition`, starting at phase 10 as MAME's `STEPPER(…, 0xa)`.
  - The paper row is `stepPosition / 8` (MAME's ratio 1/8).
  - MAME also nudges the carriage stepper so its page view updates; the thermal printer has no carriage, so TiMac leaves it out.
- **Feed button:** asserts INT1 through `TMS9901CRU.setPeripheralInterrupt(.thermalPrinter, …)`. INT1 is wired-OR with the HFDC and the RS232 cards; MAME's EXTINT* reaches the same INT1. The DSR's interrupt routine advances the paper while the button is held.
  - The window's button and the paper-feed key (End, or as chosen in Settings > Keyboard; `TIKey.paperFeed`, pressed by `KeyboardMatrix`) go through `pressFeed(_:)`, which holds a tap at least 0.15 s so the routine sees it.
  - MCP's `feed` sets `feedRequested` for its own duration.
  - The CPU thread applies `feedRequested` in `advance`, so the interrupt changes on the CPU thread.
- **Reset:** clears U4, U5 and the monoflop (MAME's `clear_latches`); the column latches follow the monoflop.

## Paper and jobs

- **Geometry:** MAME's paper is 242 pixels across at 120 dpi (about 2 in) and 72 rows per inch. `ThermalPaper` keeps the current job as rows of 242 bits.
- **Threads:** the CPU thread calls `burn(_:row:)` and `moved(to:)` under a lock.
- **Jobs:**
  - A job starts with the first dot or paper movement.
  - A 0.25 s timer on the paper's queue ends it after `idleSeconds` with neither, or Print ends it (`printNow`).
  - The strip runs from the first to the last burnt row; a job with no dots (paper feed only) isn't printed.
- **Pages:** `ThermalPaper.pages(of:)` draws the strip at true size on 144 dpi images of the Letter page's printable area (`PrinterEndpoint.printableRect`, ½ in clear at the top and bottom), centered across, 10 in (720 rows) per page.
- **Output:** pages go through `PrinterEndpoint.deliver`, shared with the FX-80. That means a Mac printer through `NSPrintOperation` with no panels, or a new `TiMac Print <date>.pdf` in the folder.
- **Saved settings:** `ThermalPrinterOutput` (printer name, or a PDF folder bookmark, and idle seconds) is JSON under `ThermalPrinterOutput` in UserDefaults.
  - The window and MCP both edit the saved value field by field (`change` in the view model), so a control setting its own value doesn't undo an MCP change.
- **Window:**
  - It shows the current job down to the print head, or the last job.
  - The strip is drawn at 72/120 pt per pixel across and 1 pt per row, times the zoom.
  - It scrolls to the newest row when `generation` changes.

## Notes

- The DSR accepts only `OUTPUT`: `OPEN #1:"TP"` without it gives I/O error 03, in MAME too. `LIST "TP"` and `OPEN #1:"TP",OUTPUT` work.
- **Saved states** hold the latches, the monoflop and its timer, and the stepper (`MemoryBus.SavedState.thermalPrinter`). The paper and the job in progress aren't saved.
- **Checked against MAME 0.289** (`-ioport thermal`): the same `LIST "TP"` output (line wrap, left margin, glyphs), and the same I/O error 03.
