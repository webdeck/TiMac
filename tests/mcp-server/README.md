# MCP server

Covers the `-MCPServer` launch flag and its `type`, `read_screen` and `state` tools (`docs/mcp.md`).

## Steps

`call` posts a tool call and prints its text:

```bash
call(){ curl -s -m 120 -X POST localhost:9950/mcp -d "$1" | python3 -c 'import json,sys; r=json.load(sys.stdin)["result"]; print(r["content"][0]["text"])'; }
```

1. Quit TiMac. Launch `open -g -a <built TiMac.app> --args -MCPServer YES`, with Extended BASIC inserted.
2. `curl -s -X POST localhost:9950/mcp -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'`
   - Expected: `type`, `read_screen`, `state`.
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

## Results

2026-12-02: steps 2–8 passed (PICO9918 PRO, Extended BASIC; step 8 with Haiku).
