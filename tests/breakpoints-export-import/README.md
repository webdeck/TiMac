# Breakpoints export and import test

Export… and Import… in the Breakpoints window (see **Saved settings** in `docs/breakpoints.md`).

Last run: 2026-12-18. steps 1–7 passed; step 8 passed 2026-12-25 on `main` (full-screen control; Replace imports the file).

## Steps

1. Build the `TiMac` scheme and launch it with `-AutomationMenu YES`. Make an empty scratch folder holding `bad.json` (`echo x > bad.json`), and open it with `open -g -a <built TiMac.app> <folder>` so file panels use it.
2. Window > Breakpoints. Press + (a PC breakpoint at the stopped PC, off) and tick **Write to read-only GROM**.
3. Export… with Automation > Show State's File names empty: `Breakpoints.json` appears in the folder, with one breakpoint (`"kind" : 0`, `"isEnabled" : false`) and `"checks" : [2]`.
4. Remove the breakpoint and untick the check.
5. Type `bad.json` into File names, then Import…: Last message reads "Unable to import bad.json …", and nothing changes.
6. Type `Breakpoints.json` into File names, then Import…: the breakpoint (same address) and the check are back.
7. **Versions.** In the folder, make `newer.json` (`{"version":99,"breakpoints":[],"checks":[]}`) and `old.json` (no `version`: `{"breakpoints":[{"address":256,"id":"C5B01B54-A18B-4898-8655-612F431E94E2","isEnabled":false,"kind":0}],"checks":[1]}`). The export from step 3 has `"version" : 1`. Import `newer.json`: "Unable to import newer.json It was saved by a newer TiMac (breakpoints format 99; this version reads up to 1)", nothing changes. Import `old.json`: a PC breakpoint at >0100 and **Write to read-only ROM**.
8. Without the automation flag, with a breakpoint set, Import… asks "Replace the current breakpoints?"; Cancel keeps them.

Drive it with the MCP tools (launch with `-MCPServer YES` too): `open_window` `breakpoints` and `ui` `press` for +, the check and Export…/Import…; fill in File names with `ui` `{"window":"Automation State","action":"set","id":4,"value":"bad.json","submit":false}` (Automation > Show State opens it: `menu` `choose`). No full-screen control is needed for steps 1–7. Step 8 stays by hand: without `-AutomationMenu`, Import… opens the Open panel first, which runs out of process (`alert` can only cancel it).
