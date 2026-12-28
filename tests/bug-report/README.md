# Bug report

Covers Help > Report a Bug… (`docs/bug-reports.md`).

## Steps

0. Make a crash report: launch the test app, `kill -ABRT` its process ID, and wait for a new `TiMac-*.ips` in `~/Library/Logs/DiagnosticReports`.
1. Launch with `-MCPServer YES -AutomationMenu YES`; `open -g -a <app> library/carts`, then `open` `extended_basic.rpk`.
2. `type` `" 2{READY}10 PRINT \"BUG HERE\"\nRUN\n"`.
3. Make an empty folder in the repo (the sandbox blocks `/tmp`) and `open -g -a <app> <folder>` so it is the automation folder.
4. `open_window` `bugReport` (it pauses the emulator; `pause` first if the window was already open). `ui` `{"window":"bugReport"}`: **Save Report…** is `[disabled]`. `ui` `set` 20+ characters into the first two text boxes (by `id`); it enables. `ui` `press` it.
5. `unzip -l` the zip in the folder, and unzip it.
6. `pause`, then `load_state` the extracted `state.tistate`; `read_screen`.
7. Delete the folder.

## Expected

- While the window is open `state` shows `Running false`; after it closes, `Running true`.
- The zip has `report.md`, `state.tistate`, `screen.png`, `emulator.txt`, `settings.txt`, `log.txt`, and `disk-commands.txt` / `logs/` when they have content.
- `crashes/` has at most 5 reports, the one from step 0 among them, all with the test app's `bundleID` (`head -1`), and each still parses (a JSON line, then JSON).
- The cartridge row's SHA-1 in `report.md` matches `shasum library/carts/LANGUAGE/BASIC/extended_basic.rpk`.
- `grep -r /Users/<you>` over the extracted text files finds nothing.
- `log.txt` has the `MCP: listening` and `Automation:` lines.
- The restored screen shows `BUG HERE` under `RUN`.
- The browser opens GitHub's new issue page with the title and body filled in (don't submit).

Run 2026-12-18 (TiMac Test build, MCP tools): passed; the GitHub page opening not checked.

Run 2026-12-24 (TiMac Test build, `crashes/` only): passed.
