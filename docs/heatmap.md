# Heat Map

**Window** > **Heat Map** (`⇧⌘H`): which bytes the CPU reads, writes and executes, over a time range. Store: `TiMac/Emulator/HeatMap.swift`. Window: `HeatMapViewModel.swift`, `HeatMapView.swift`. MCP: the `heatmap` tool (`docs/mcp.md`).

## What is recorded

- Only while the window is open (`HeatMap.isWindowOpen`, set in the view's `onAppear`/`onDisappear`) or after the MCP tool's `record`. Otherwise every hook costs one Bool test (`HeatMap.shared.isRecording`).
- Layers: **Read** (CPU data reads with an instruction, as breakpoints count them), **Write**, **Execute** (`TMS9900CPU.fetchAtPC`, flagged by `MemoryBus.isInstructionFetch`). `isFetching` reads that aren't fetches (a MOV's discarded destination read) count as nothing. Debugger peeks and pokes (no instruction, or `ignoreSideEffects`) don't count.
- A word access counts both bytes; a byte access one. Read-before-write of a byte write isn't a read.
- Not memory, so not counted: the ports >8400->9FFF, the SAMS mapper registers at >4000 (mapper access on), >4000->5FFF with no card selected, and card registers (`DSRMemoryPool.heatOffset` returns nil: the FD1771/WD ports, HFDC tape/HDC/clock, TIPI's >5FF8->5FFF). Scratchpad mirrors count at >83xx.
- VRAM: CPU accesses through >8800/>8C00 only (the byte read is the one behind the address register's prefetch); the VDP's own rendering isn't counted, nor a V9938's command engine.
- GROM: the data port, by GROM address (all bases folded into the GROM tab).

## Spaces

| Tab | Space | Offset |
|---|---|---|
| CPU | `CPU` | CPU address |
| VRAM | `VRAM` | VRAM address; on a V9938 the physical one, to >2FFFF (over 64K only the 4K blocks used show). A click opens the VDP Explorer's VRAM tab at its page |
| GROM | `GROM` | GROM address |
| Banked | `SAMS RAM`, `Myarc RAM`, `CorComp RAM`, `Horizon RAM` | Physical offset in the card's RAM (`PagedCardRAM.ramHeatOffset`); Horizon includes the >5800 window pages and RAMBO at >6000 |
| Banked | `Geneve RAM` | Physical offset in the Geneve's 2 MB, its simulated GROMs (pages >38->3F) and cartridge pages included. The mapped address counts in the CPU tab too; registers don't count, and on-chip RAM only in the CPU tab. An instruction counts when it's decoded, not at the TMS9995's prefetch |
| Banked | `Cartridge ROM` | `Module.currentRomBank` × 8K + (address − >6000) |
| Banked | `GROM bases` (not on a Geneve) | base × >10000 + GROM address (base from the port address, bits 2–5) |
| Banked | `P-Code GROM` | GROM address in the P-Code card (reads only; recorded in `PCodeCard.readGROM`) |
| Banked | `DSR >xxxx <card>` (`dsrViewName`, the CRU Explorer's card name) | `DSRMemoryPool.heatOffset`: the window offset, plus the ROM bank where a card has one (CorComp FDC, Myarc DDCC, HFDC ROM pages, CorComp memory card), card RAM above the ROM |

A banked space appears once touched. Spaces grow to the highest 4K chunk touched.

## Time and storage

- Time is emulated: `MemoryBus.advancePeripherals` passes the CPU's cycles to `HeatMap.advance`, 50,000 cycles a tick, 60 ticks a second. Paused or not recording, time stands still. Turbo runs it faster in host time.
- Per space, 4K chunks allocated on first touch. Per byte and layer: `current` (open second), `window` (sum over the range), `total` (since reset, saturating), `lastTick`; per byte `lastPC` (`TMS9900CPU.instrPC`).
- Each closed second becomes a packed delta list (`offset << 32 | layer << 30 | count`) in a 60-slot ring. Closing adds it to `window` and subtracts the second that ages out. Changing the range rebuilds `window` from the ring; **Since reset** shows `total` instead.
- Memory: about 200 KB per touched chunk, plus the ring (8 bytes per byte-layer touched per second, 60 seconds). A program sweeping all 8 MB of SAMS costs hundreds of MB.
- One `NSLock`. Recording takes it per access; the window samples one chunk per lock hold, so the CPU thread never waits long.

## The window

- Controls: tab; Banked space picker; Read/Write/Execute toggles; **Count** (accesses in the range) or **Recency** (1 at the last access, fading to 0 over the range); **Log scale** (Count only); **Range** 1–60 s or **Since reset**; **Reset** (all spaces, running or paused).
- Tabs CPU, VRAM, GROM, Banked (last, next to its space picker).
- Colors add per byte: write red, read green, execute blue. Count intensity is relative to the space's maximum per layer, with a floor of 0.2 so a byte used once still shows next to a busy loop.
- Minimap: the whole space (for spaces over 64K, only the 4K chunks with any history, end to end, with a gray line where a gap was left out; `usedChunks`, `minimapPosition`), 256 pixels a row, max-pooled (a power of two bytes per pixel, so up to 256 rows). Drag rows to show them in the detail (up to 16K); click to center 4K on a point. The yellow box is drawn around the detail's bytes (not over them), narrowed to its columns when it's within one row: in an 8 MB SAMS a 4K page is 32 pixels of one row.
- Detail: 32 bytes a row (no zoom: a slider was tried and dropped), cells in whole points filling the width, so there is no horizontal scrolling and every row's grid line lands on a pixel (fractional cells dropped lines at some sizes). Rows are drawn lazily (`LazyVStack` of `Canvas` rows). Hover shows the address (bank/page for banked spaces), counts in the range and since reset, how long ago each layer was last touched, and the PC of the last access; the tooltip sits over the scroll view, right of and below the pointer when it fits, else left or above, never past an edge. Click opens the byte's explorer: Memory Explorer (CPU, the card's page view for card RAM, or the card's DSR source for `DSR >xxxx <card>`), VDP Explorer's VRAM tab, the GROM Explorer, or the Module Explorer for Cartridge ROM (the ROM bank at that offset of the image, else the one mapped at the address). The hover is cleared when the space changes or the pointer leaves, so a tooltip never shows an offset of the last space.
- Until rows are chosen, the detail shows >8000 for the CPU and otherwise the first 4K with any history (`HeatMap.firstUsed`), so an 8 MB SAMS opens where XB put its data, not on page 0. Chosen rows are remembered per space. The detail's scroll view is keyed by space and rows (`.id`), so it starts at the top for each. A banked space a reset clears stays chosen, listed and empty, until it's used again (no jumping to another space).

## Replaced

The old `HeatmapEntry`/`Heatmap` (filled only from instruction decode with Settings > Debugging > CPU Instructions, and logged on turning that off) is gone.
