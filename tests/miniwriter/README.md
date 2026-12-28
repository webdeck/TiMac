# Miniwriter III+

Needs the test build, the MCP server, and in a scratch folder such as `build/miniwriter` (git-ignored): the V1.3 dump (`miniwriterIII.bin`, SHA-1 `b99099bc5a6c85d9ae9b2869aea222d44518c08f`) and `db_miniwriter_2_10.rpk`, `_14` and `_16` from `library/carts/BUSINESS/WRITING`.

Launch with `-MCPServer YES -AutomationMenu YES`, then `open -g -a <app> build/miniwriter`. Use absolute paths. Start each cartridge with `open`, a space, `2`, and wait 1.5 s after `EOF V` shows: keys typed sooner are lost. Give `type` a `key_ms` of 100 or more, or the editor misses ENTER.

Last run: 2026-12-27, all steps passed.

1. `serial` `disconnect` `Miniwriter PIO`, start each version: the title is `M I N I W R I T E R   I I` (it shows briefly; poll `read_screen`). Type text, `{CTRL+3}`, more text: nothing is sent and the TI goes on.
2. `connect` `Miniwriter PIO` `file`, `append: false`, start each version: the title ends `I I I`. Three lines and `{CTRL+3}`: the file holds each line followed by LF CR.
3. `connect` it to `printer` with a `pdf_folder` and `idle_seconds: 3`, `{CTRL+3}`: a PDF with the text appears.
4. `pause`, `save_state`, `load_state`, `resume`, `{CTRL+3}`: the same text prints.
5. `connect` it as `null_modem` to `PIO/1`: after `{CTRL+3}` the bytes wait at `PIO/1`. `disconnect` frees both ends. A null modem to `RS232/1` is refused, and so is `send`.
6. Quit and launch: the cartridge and the connection are back.
7. Serial Explorer, Port `Miniwriter PIO`: Terminal's field and button are dimmed; Registers shows the port's status and last byte. The Module Explorer shows the same two rows. With another cartridge, the Port list adds "(cartridge not inserted)".
8. Regression: RS232/PIO card 1 on, `PIO/1` to a file, Extended BASIC `OPEN #1:"PIO"`, `PRINT #1:"VIA CARD"`: the file holds the line.
