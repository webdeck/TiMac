# MCP server

Launched with `-MCPServer YES`, the app serves MCP at `http://127.0.0.1:9950/mcp` (`-MCPPort N` changes the port; TIPI uses 9900 and 9901). Without the flag nothing listens. Code: `TiMac/MCPServer.swift`, started from `AppDelegate.applicationDidFinishLaunching`.

```bash
open -g -a <built TiMac.app> --args -MCPServer YES
```

It can be combined with `-AutomationMenu YES`. The repo's `.mcp.json` points Claude Code at it. Claude Code leaves a project's `.mcp.json` server pending until the user approves it once (`claude mcp list` shows "Pending approval"; run `claude` in the repo to approve). The app must be running before the session connects (or reconnect with `/mcp`). A headless run can load it without approval: `claude -p '…' --mcp-config .mcp.json --strict-mcp-config` (see `tests/mcp-server`).

## Transport

Streamable HTTP, JSON responses only: `POST` a JSON-RPC message, get one JSON reply (`202` for a notification). No SSE stream, no sessions: `GET` and `DELETE` get `405`. One request per connection (`Connection: close`). Bodies over 1 MB get `400`. It listens on 127.0.0.1 only, but any local process can connect, which is why it's behind the flag. The sandbox's `network.server` entitlement (there for the built-in TIPI) covers it. Everything runs on the main queue, never on the CPU or VDP thread.

## Tools

| Tool | Arguments | Does |
|---|---|---|
| `type` | `text`, `wait` (default true) | `TextPaster.typeText`, with the same `{…}` escapes as `app_type` into the keyboard text input (`docs/input.md`). With `wait`, replies once the last key has been seen (`TextPaster.whenFinished`); a later `type` replacing it also ends the wait. The reply comes as `RUN` starts, so follow with `{READY}` in the text to wait for the program to end at a prompt |
| `read_screen` | none | The name table as text: 24 rows of 32 columns (40 in Text mode), trailing spaces trimmed, anything outside printable ASCII as `·`. TI BASIC's and Extended BASIC's >60 character offset is detected by which reading has more printable characters; under it the edge character (31) is a space and the cursor (30) `_`. Bitmap, multicolor and F18A 80-column screens aren't decoded |
| `state` | `watch` (hex, default 8300) | The Automation State panel's text (`AutomationStateView.stateText`). Its keyboard scans per second count since the last call from either the panel or this tool |

Check by hand:

```bash
curl -s -X POST localhost:9950/mcp -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"read_screen"}}'
```

Later tools (`peek`/`poke`, `open`, `reset`, `pause`/`step`, `screenshot`, `wait_for_text`) are planned in `docs/mcp-server-plan.md`.
