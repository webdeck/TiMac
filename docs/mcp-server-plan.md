# Plan: built-in MCP server for testing

Status: phases 1 and 2 built (see `docs/mcp.md`), in one file, `TiMac/MCPServer.swift`, rather than the three below. Phase 2 differs from the table: `reset` has no `kind` (the CPU has only the system reset), `poke` needs a pause in every space, and `open` needs `-AutomationMenu YES`. Phase 3 not started.

## Goal

Let Claude (or any MCP client) drive and inspect a running TiMac directly, instead of screenshots, `app_type`, temporary `onAppear` hooks and `open -g -a`. A typical test ("type a program, run it, check the output") should take two tool calls: `type`, then `read_screen`.

## Constraints

- **Off by default.** Starts only with a launch flag, `-MCPServer YES` (read like `Automation.isEnabled`, from `UserDefaults`'s argument domain). The port is `-MCPPort N`, default 9950. TIPI uses 9900 and 9901.
- **Localhost only.** Listen on 127.0.0.1 and reject other peers. Any local process can connect, which is why the server stays behind the flag.
- **Sandbox:** no change needed. `com.apple.security.network.server` is already granted for the built-in TIPI.
- **Threads:** run each tool on the main queue, where `TextPaster` (`@MainActor`) and the models live. Never run one on the CPU or VDP render thread (see **Threads and timing** in CLAUDE.md). Reads use the existing side-effect-free paths: `readByte(…, ignoreSideEffects: true)`, `VDP.current.vram`, `registers`, `statusRegister`.
- **No new dependency.** The transport is MCP's Streamable HTTP: JSON-RPC 2.0 over `POST /mcp`, with plain JSON responses and no SSE stream. Build it on `NWListener` (Network.framework) and `JSONSerialization`. Only `initialize`, `notifications/initialized`, `tools/list` and `tools/call` are needed.
- **App-only code.** Put it in `TiMac/MCP/`, not `HFDC/`. Add the files through Xcode so they join the target.

## Files

| File | Contents |
|---|---|
| `TiMac/MCP/MCPServer.swift` | `NWListener`, a minimal HTTP/1.1 request parser (Content-Length bodies only), JSON-RPC dispatch, and starting from `AppDelegate.applicationDidFinishLaunching` when the flag is set |
| `TiMac/MCP/MCPTools.swift` | Tool table: name, description, input JSON schema, and an `async` handler on `@MainActor` |
| `TiMac/MCP/ScreenText.swift` | Converts the VDP name table to text |
| `docs/mcp.md` | Replaces this plan once built: how to launch, tools, and the `claude mcp add` line |
| `.mcp.json` (repo root) | `{"mcpServers":{"timac":{"type":"http","url":"http://127.0.0.1:9950/mcp"}}}` so Claude Code finds it |

## Tools

### Phase 1 (core: about 3 hours)

| Tool | Input | Does | Built on |
|---|---|---|---|
| `type` | `text`, `wait` (default true) | Types with the `{…}` escapes, the same as `app_type` into the keyboard text input. With `wait`, returns when typing finishes (60 s cap) | `TextPaster.shared.typeText`, plus a completion callback fired from `finish()` and `stop()` |
| `read_screen` | none | Returns the 24 rows as text. Handles Graphics I/II (32 columns) and Text mode (40 columns). Non-printable bytes become `·`. In Graphics I, TI BASIC adds an offset of >60 to characters; Extended BASIC and the console don't. Detect this by checking which offset produces printable text, or take an `offset` argument | `VDP.current.registers` (R0/R1 mode, R2 name table) and `vram` |
| `state` | none | The text the Automation State panel shows: PC, WP, ST, R0–R15, >8379, VDP registers and status, scans per second, and pasting/turbo | `AutomationStateView.stateText(watch:)`, made non-private |

### Phase 2 (control: about 3 hours)

| Tool | Input | Does | Built on |
|---|---|---|---|
| `peek` | `space` (cpu, vram, grom), `address`, `length` ≤ 4096 | Returns a hex dump | `MemoryBus.readByte(…, ignoreSideEffects: true)`, `vram`; GROM through the existing GROM read path (check that it has a no-side-effect read) |
| `poke` | `space`, `address`, `bytes` (hex) | Writes memory. VRAM only while paused, as the VRAM view does | Whatever the memory views' edit path uses (see **memory edits** in `docs/ui.md`) |
| `open` | `path` | Opens a cartridge, disk or tape | `AppDelegate.application(_:open:)`. The sandbox blocks paths that weren't granted, so either require the path to be inside `Automation.folder` or return a clear error |
| `reset` | `kind` (cpu, system) | Resets | `TMS9900CPU.reset()`, `resetSystem()` |
| `pause` / `resume` / `step` | `count` for step | Pauses, resumes, single-steps | `TMS9900CPU` methods of the same names |
| `screenshot` | none | Returns the latest frame as a PNG image block | `VDP.current.latestFrame(ifNewerThan: 0)` encoded with `NSBitmapImageRep` |

### Phase 3 (optional, only if needed)

- `wait_for_text` (`text`, `timeout`): polls `read_screen` every 100 ms until the screen contains the text. This replaces `{WAIT}` guesses after `RUN`.
- Breakpoints: add, list and clear, reusing the Export/Import JSON format.
- Joystick hold/release, from the Automation menu's actions.

## Steps

1. Add the `-MCPServer` flag and `MCPServer` with `initialize` and `tools/list` only. Check it with `curl -s -X POST localhost:9950/mcp -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'`.
2. Add the `TextPaster` completion callback and the `type` tool.
3. Add `ScreenText` and `read_screen`. Check them on the title screen (32 columns), in TI BASIC (>60 offset) and in Extended BASIC.
4. Add `state`.
5. Add `.mcp.json` and connect from Claude Code. Rerun `tests/paste-994` through the tools instead of `app_type`.
6. Phase 2 tools, one at a time, each checked in the app.
7. Write `docs/mcp.md`, add it to the docs table in CLAUDE.md, and update **Debugging the running app** there to prefer the MCP tools. Delete this plan.
8. Add `tests/mcp-server/README.md` with the steps from 1, 3 and 5 and their expected results.

## Risks

- **`type` completion:** `TextPaster` has no callback today. `finish()` and `stop()` both need to fire it, and a `stop()` from a new `paste` must not leave a request hanging. Use the `generation` counter.
- **Screen text in bitmap mode (Graphics II):** the name table still maps characters, but games may load their own patterns. Expect garbage there. `screenshot` covers it.
- **HTTP parsing:** keep it to what Claude Code sends: one request per connection is fine. Answer anything else with 400. Cap the body at 1 MB.
- **Main-queue stalls:** a `type` with `wait` awaits without blocking. It must never sleep on the main thread, since that freezes the UI refresh.
