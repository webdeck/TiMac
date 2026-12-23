# V9938 breakpoints test

Breakpoints, the uninitialized VRAM check and the heat map on a V9938 (`docs/breakpoints.md`, `docs/heatmap.md`). `v99brk.a99` sets Graphic 4 and palette entry 5, starts a fill (HMMV) and a copy (HMMM) through the indirect port, writes >19234, then reads a filled byte (>10A05), a copied one (>12C05) and one never written (>15000).

Last run: 2026-12-22, passed.

## Steps

1. Assemble outside the repo: `python3 xas99.py -R -o <folder>/v99brk.obj -L <folder>/v99brk.lst v99brk.a99`.
2. `tools/build-test-app.sh`, launch it with `-MCPServer YES -AutomationMenu YES`, `open -g -a <built TiMac.app> <folder>`. Settings > Video: V9938.
3. `breakpoints` `set` `{"checks":[9]}`, `reset`, wait 1 s, `pause`, `load_object` `v99brk.obj` with `start` `START`.
4. `set` `{"breakpoints":[{"kind":26,"address":0,"endAddress":15,"value":1330},{"kind":27,"address":0,"endAddress":15},{"kind":9,"address":44},{"kind":4,"address":"19234"}],"checks":[9]}`, then `resume` and `state` for each stop:
   - "Wrote >532 to V9938 palette entry 5 by >A028 (PAL+10)…"
   - "Wrote >AA to VDP register 44 by … @>8C06"
   - "V9938 command HMMV (fill, by bytes) to 10, 532, 30 × 40 …"
   - "Wrote >00 to VDP register 44 …" (the copy's), then "V9938 command HMMM (copy, by bytes) from 10, 532 to 10, 600, 30 × 40 …"
   - "Wrote >77 to VRAM >19234 …"
   - "Read >00 from uninitialized VRAM >15000 by … (READNO+16) …" (any value). No stop at READOK or READCP.
5. `open_window` `breakpoints`: the VRAM address has 5 digits; `ui` `set` it to `3FFFF`: it becomes `2FFFF`.
6. `open_window` `heatMap` `tab` `VRAM`: 5-digit addresses. Click the map low down, then a byte: the VDP Explorer's VRAM tab opens at its page and offset.
7. Settings > Video: TMS9918A, `breakpoints` `set` `{"breakpoints":[{"kind":9,"address":0,"endAddress":7}]}`, `reset`: the first stop is register 0 or 1 with the VDP's own registers, not a pair shifted by a byte. The heat map's VRAM tab shows >0000->3FFF only.
