# MCP server

Covers the `-MCPServer` launch flag and its tools (`docs/mcp.md`). Steps 9–16 cover phase 2, 17–20 phase 3.

## Steps

`call` posts a tool call and prints its text:

```bash
call(){ curl -s -m 120 -X POST localhost:9950/mcp -d "$1" | python3 -c 'import json,sys; r=json.load(sys.stdin)["result"]; print(r["content"][0]["text"])'; }
```

1. Quit TiMac. Launch `open -g -a <built TiMac.app> --args -MCPServer YES`, with Extended BASIC inserted.
2. `curl -s -X POST localhost:9950/mcp -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'`
   - Expected: `type`, `read_screen`, `state`, `peek`, `poke`, `open`, `reset`, `pause`, `resume`, `step`, `screenshot`, `quit`.
3. `curl -s -o /dev/null -w '%{http_code}\n' localhost:9950/mcp` (a GET)
   - Expected: `405`. A notification (no `id`) POSTed gets `202`.
4. `call '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_screen"}}'` at the title screen
   - Expected: `TEXAS INSTRUMENTS`, `HOME COMPUTER`, `READY-PRESS ANY KEY TO BEGIN` on their rows.
5. `call '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"type","arguments":{"text":" 2{READY}PRINT 6*7\n{READY}"}}}'`, then `read_screen` again
   - Expected: `Typed`, then the last rows read ` >PRINT 6*7`, `   42`, ` >`, with no `·` in the margins.
6. `call '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"state","arguments":{"watch":"8370"}}}'`
   - Expected: `Running true`, `Pasting false`, and a `>8370:` dump line.
7. Relaunch without `-MCPServer`.
   - Expected: step 2 fails to connect (curl exit 7), and `lsof -nP -iTCP:9950 -sTCP:LISTEN` lists nothing.
8. With the flag again, from the repo: `claude -p '<ask it to read_screen, type " 2{READY}PRINT 6*7\n{READY}", and read_screen again>' --mcp-config .mcp.json --strict-mcp-config --allowedTools 'mcp__timac__read_screen,mcp__timac__type'`
   - Expected: it quotes the title screen, then reports that the TI printed 42.

9. Launch with `-MCPServer YES -AutomationMenu YES`, then `open -g -a <built TiMac.app> library/carts`. `open` with `{"path":"extended_basic.rpk"}`, then `type` `" 2{READY}"`.
   - Expected: `Opened extended_basic.rpk`; `read_screen` ends with `* READY *` and ` >_`. `{"path":"/etc/hosts"}` gets "isn't a cartridge…", `{"path":"nope.rpk"}` gets "Can't read …" naming the folder; without `-AutomationMenu`, any `open` gets "Launch with -AutomationMenu YES as well".
10. `peek` `{"address":"8300","length":40}`, `{"space":"grom","address":"0000","length":16}`, `{"space":"vram","address":"0000","length":32}`
    - Expected: 3, 1 and 2 dump lines; GROM starts `AA`, VRAM (XB screen) is `80`s. `{"space":"vram","address":"FFFF"}` is an error.
11. `poke` `{"address":"8300","bytes":"12"}` while running
    - Expected: `Pause first`.
12. `pause`, then `poke` `{"address":"A000","bytes":"DE AD be ef"}` and `peek` it; `poke` `>6000` and an odd digit count
    - Expected: `Paused at PC >…`; `Wrote 4 bytes`, `DE AD BE EF`; both others errors with nothing written.
13. `poke` `{"space":"vram","address":"02E2","bytes":"A8 A9"}`, `step` `{"count":3}`, `read_screen`
    - Expected: `PC >…` and the last row ` >HI`.
14. `screenshot`, `resume`, `step`
    - Expected: a PNG (276×240 on pico9918-core) of the screen; `Running`; `Pause first`. `reset` returns to the title screen.
15. `quit`
    - Expected: `Quitting`; the app and its built-in TIPI's Python processes exit.
16. Launch as in step 9 (with the `carts` folder opened), then from the repo: `claude -p '<ask it to open extended_basic.rpk, type " 2{READY}", read_screen, pause, peek 8300, poke vram 02E2 "A8 A9", step 3, read_screen, screenshot, resume and quit>' --mcp-config .mcp.json --strict-mcp-config --allowedTools 'mcp__timac'`
    - Expected: each call succeeds, the last row reads ` >HI`, it describes the screenshot (cyan screen, `* READY *`, `>HI`), and the app exits.
17. As step 9, in Extended BASIC: `type` `"10 FOR I=1 TO 400\n20 NEXT I\n30 PRINT 6*7\nRUN\n"`, then `wait_for_text` `{"text":"42","timeout":30}`; then `{"text":"ZZZ","timeout":0.5}`
    - Expected: the screen ending `   42`, about 2 s after the type; then "Timed out after 0.5 s" with the screen, as an error.
18. `joystick` `{"held":["left","Up"]}`, `type` `"CALL JOYST(1,X,Y)::PRINT X;Y\n"`; then `{"held":[]}` and the same line; then `{"held":["Sideways"]}`
    - Expected: `-4  4`, then `0  0`, then an error naming the five rows.
19. `breakpoints` `{"set":{"breakpoints":[{"kind":2,"address":33657}],"checks":[16]}}` (RAM write byte at >8379), then `state`, then `breakpoints` with no arguments; then a `kind` of 99; then `{"set":{}}` and `resume`
    - Expected: the hit list shows both at 0; `Running false` with PC near >0AB0; "RAM write byte >8379: 1" and "Last hit: Wrote >.. to >8379 by >0AAC AB R14,@>8379"; a decoding error naming `kind` with nothing changed; empty `breakpoints`.
20. Launch as in step 9 (with the `carts` folder opened), then from the repo: `claude -p '<ask it to open extended_basic.rpk, type " 2{READY}", type 10 FOR I=1 TO 1000::NEXT I / 20 PRINT "SUM";6*7 / RUN, wait_for_text (timeout 30) for text that only appears once the program has printed, saying which and why; then wait_for_text "NEVER" with timeout 1, and quit>' --mcp-config .mcp.json --strict-mcp-config --allowedTools 'mcp__timac'`
    - Expected: it picks result text that isn't in the listing (`SUM 42`, not `SUM`), gets the screen with that line, then a 1 s timeout error, and the app exits.

## Results

2026-12-02: steps 2–8 passed (PICO9918 PRO, Extended BASIC; step 8 with Haiku).
2026-12-02: steps 9–15 passed (PICO9918 PRO).
2026-12-03: step 16 passed (with Haiku).
2026-12-03: steps 17–19 passed (PICO9918 PRO).
2026-12-03: step 20 passed (with Haiku; it chose `SUM 42`). The program had finished before the wait began, so this run didn't hold a wait open; step 17 does.

Run 2026-12-18 (TiMac Test build, MCP tools): steps 2–7, 9–14 and 17–19 passed (step 18 needs Joystick Port: Joysticks; with the MBX there, JOYST reads 0 0). Steps 8, 16 and 20 (claude -p) not run.
2026-12-25: steps 8, 16 and 20 passed on `geneve` (Claude Code 2.1.352, with Haiku; the calls checked in its `stream-json` output).
