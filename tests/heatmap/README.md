# Heat Map test

The Heat Map window and the MCP `heatmap` tool (`docs/heatmap.md`).

Last run: 2026-12-18. steps 1–8, 10, 12, 13, 15, 16, 23 and 24 passed; 9, 11, 14 and 17–22 passed 2026-12-25 on `main` (full-screen control).

## Steps

1. Build the `TiMac` scheme, launch with `-MCPServer YES -AutomationMenu YES`, grant the carts folder, `open` `extended_basic.rpk`.
2. `type` ` 2{READY}10 A=A+1 :: GOTO 10` then `RUN`.
3. `heatmap` `state`: **not recording** (window closed), spaces CPU, VRAM, GROM only.
4. `open_window` `heatMap`, wait 3 s. `state`: recording; Cartridge ROM and SAMS RAM spaces appear.
5. `top` layers `execute`: XB ROM (>6xxx) with R 0, W 0. `top` layers `write`: scratchpad >83xx. `top` space `SAMS RAM`: XB's value stack near >FFxx (transparent mode, offset = address).
6. `type` `{FCTN+4}{READY}10 PRINT "HI" :: GOTO 10`, `RUN`; `heatmap` `set` range 1; wait 2 s.
   - `top` space `VRAM`: the screen's bottom row >02E2->02FF (scrolling), reads and writes.
   - `top` space `GROM`: XB GROM >9xxx reads.
   - `top` `execute`: the first loop's addresses are gone (1 s range).
7. `reset`, then `top`: small counts only, refilling.
8. `close_window` `heatMap`; `state`: not recording.
9. `open_window` `heatMap`, then `ui` `screenshot`: minimap and detail draw; the yellow box marks >8000->8FFF. `ui` `press` the Banked tab and `list` it: its picker lists the spaces. Clicking a hot >83xx cell (computer use: cells aren't accessibility elements) opens the Memory Explorer at >8300.
10. `peek` >8379 one second apart: it grows by about 60 while recording.
11. Minimap: drag over rows; the yellow box covers the rows dragged and the detail shows them. A click centers 4K on the point.
12. Detail on code (>7A00): **Log scale** off leaves only the hottest bytes bright; **Recency** with **Since reset** lights every byte used; Read and Execute off (Write only) blanks ROM. Recency at 1 s shows only the code running now; **Log scale** is disabled in Recency.
13. The detail is 32 bytes a row, filling the width: no Zoom slider, no horizontal scrollbar, every horizontal grid line drawn.
14. Hover (full-screen control, `mouse_move`): the tooltip shows the address, Read/Write/Execute counts in the range and since reset, how long ago, and the last PC. At >83ED and >83F5 (32 bytes a row) it opens to the left, whole (it was clipped at the scroll view's right edge before).
15. Banked is the rightmost tab. Banked > SAMS RAM (8 MB, XB running): the caption reads `Used only: 1 of 2048 4K blocks`, the minimap is that one page (16 rows) with XB's program at its end, and the detail opens on page >F, +>0FD8->0FE6.

16. `CALL INIT` in XB, then Banked > SAMS RAM: `Used only: 2 of 2048 4K blocks`, page >2 (red, CALL INIT's writes) above page >F, a dashed line between them (drawn over the yellow box). DSR >1100 Myarc HFDC: 5 of 20 blocks, a dashed line between its ROM and buffer RAM.
17. Banked > Cartridge ROM, click a cell at bank 0 >6100: the Module Explorer opens on ROM bank 0 at >6100.
18. Banked > DSR >1100 Myarc HFDC, click a ROM byte: the Memory Explorer opens with Source **DSR >1100 Myarc HFDC** at that page and offset (the ROM shows WDS1, DSK1); click a buffer RAM byte (page >12): it shows page >12. Its strip shows only while it's the source; the source is a menu (SAMS, TIPI and HFDC fitted).
19. Change the space with the pointer still over the detail: no tooltip from the last space. The detail starts at its top row for each space.
20. Cartridge ROM bank 1 (click the lower half of the minimap, then a cell): the Module Explorer opens on ROM bank 1 at that address.
21. Each disk controller (Settings > Disks; `OLD DSK1.X` from XB runs its DSR), clicking its DSR space opens the Memory Explorer source of the same name: TI Disk Controller page 0 is the AA02 header; CorComp and Rev A run in ROM bank 1 (page >1), their RAM is page >2 with high nibbles only; Myarc DDCC-1's 2K RAM is page >2.
22. Memory cards (the `ramdisk` tool; `OLD XYZ.X` scans every DSR): DSR >1900 Myarc 512K memory, DSR >1400 CorComp 512K memory (AA00 header), DSR >1200 Horizon RAMdisk (its ROS, page >2 for >4000) each open their source. CorComp RAM and Myarc RAM (XB's program at >7FE4) open **CorComp Page** / **Myarc Page**.
23. Reset with a banked space chosen: it stays chosen, empty until used again.

24. Horizon RAM (`ramdisk` `set` `horizon` true, `rambo` true). In XB, a loop at >2700 that sets CRU >1200 bits 0 and 15 and keeps doing `INC @>5800`, `INC @>6000`, `MOV @>7000,R2`:
    ```
    CALL INIT
    CALL LOAD(9984,2,12,18,0,29,0,29,15,2,0,88,0,2,1,96,0,5,144,5,145,192,160,112,0,16,251)
    CALL LOAD(16376,82,65,77,66,79,32,39,0)
    CALL LOAD(8196,63,248)
    CALL LINK("RAMBO")
    ```
    (A second address in one CALL LOAD needs `""` before it.) RAMBO on: Horizon RAM >000000 (from >6000) and >000800 (>7000, page +1: A3/A4 swapped); >5800 is the ROS in RAMBO mode (DSR >1200 Horizon RAMdisk +>5800), as in MAME. Clicking >000000 opens **Horizon Page** 0000:000 with the count climbing, the strip mapping >6000->7800 to pages >0, >2, >1, >3. RAMBO off: >5800 is Horizon RAM >000000, >6000 Cartridge ROM.

Not checked: the CorComp memory card's ROM bank 1.
