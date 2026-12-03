# MCP server

Covers the `-MCPServer` launch flag and its tools (`docs/mcp.md`). Steps 9–16 cover phase 2.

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

9. Launch with `-MCPServer YES -AutomationMenu YES`, then `open -g -a <built TiMac.app> carts`. `open` with `{"path":"extended_basic.rpk"}`, then `type` `" 2{READY}"`.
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

## Results

2026-12-02: steps 2–8 passed (PICO9918 PRO, Extended BASIC; step 8 with Haiku).
2026-12-02: steps 9–15 passed (PICO9918 PRO).
2026-12-03: step 16 passed (with Haiku).
