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
| `peek` | `space` (`cpu`, `vram`, `grom`; default cpu), `address` (hex), `length` (1–4096, default 256) | Hex dump, 16 bytes a line with ASCII. CPU through `MemoryBus.readByte(…, ignoreSideEffects: true)` (cartridge banks and SuperAMS pages as mapped), VRAM from `VDP.current.vram`, GROM from `gromMemory` (console and cartridge) |
| `poke` | `space`, `address`, `bytes` (hex, spaces allowed) | Paused only. Writes through the memory views' `MemoryEditor` (`docs/ui.md`, **Memory edits**): the same editable ranges and no bus side effects. If any byte can't be edited, nothing is written. A VRAM edit shows from the next `step` or `resume` |
| `open` | `path` | `AppDelegate.open`, as Finder does. Needs `-AutomationMenu YES` too (no confirmation alerts, and the automation folder: `open -g -a <app> <folder>` grants the sandbox access). A relative path is taken from that folder. Only `.rpk`, disk images and tapes; replies after 0.5 s with the State panel's last message if loading reported one |
| `reset` | none | `TMS9900CPU.reset()`: the system reset of the Reset button |
| `pause` | none | Through `TMS9900ViewModel`, so the UI follows. Replies once the run thread has stopped (up to 2 s), with the next instruction's PC |
| `resume` | none | Resumes |
| `step` | `count` (1–1000, default 1) | Paused only. `TMS9900CPU.step(count:)`: each instruction renders a frame (`stepFrame`), as a Step does; the models refresh once at the end. Replies with the next PC |
| `quit` | none | Replies, then `NSApp.terminate` 0.3 s later (the app ignores `kill`'s SIGTERM) |
| `screenshot` | none | `latestFrame` as a PNG image block at the VDP's own resolution (pico9918-core includes the border). Errors while the built-in VDP is blanked |

Check by hand:

```bash
curl -s -X POST localhost:9950/mcp -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"read_screen"}}'
```

Phase 3 (`wait_for_text`, breakpoints, joysticks) is planned in `docs/mcp-server-plan.md`.
