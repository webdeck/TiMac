# .bin cartridges

Needs the test build (`tools/build-test-app.sh`) and the MCP server. Make the images in a folder outside the repository:

```bash
python3 tests/bin-cartridges/make-images.py ~/bin-test
```

## With `-MCPServer YES -AutomationMenu YES`

Grant the folder with `open -g -a <app> ~/bin-test`. For each image: `open` it, `type` a space, then `2` once the menu shows, wait a second, and `peek` >8320. The programs never read the keyboard again, so use `type` with `wait` false.

| Image | >8320 | Module Explorer board |
|---|---|---|
| `single.bin`, `titoad.bin` | `B000 B000` | standard |
| `normal-8.bin`, `first.bin`, `strike3.bin` | `B000 B001` | paged378 |
| `last.bin`, `both-9.bin` | `B003 B002` | paged379i |
| `pairC.bin`, `pairD.bin` | `B000 B001` | paged378, both files listed |
| `setG.bin`, `setC.bin` | `4752` | standard, both files listed |
| `gramG.bin`, menu item 3 | (`peek` GROM >6100: `5A`) | finalgrom-ram |
| `lonelyC.bin`, `junk.bin`, `hugeG.bin` | refused, with the reason | unchanged |

**RAM:** `ram-8.bin` counts its runs: >8324 is the count before the run, >8326 after it, >8328 the second RAM bank's. The count goes on after reopening it, after another cartridge, after `quit` and a relaunch, and from the saved value after `load_state`. Change an unused byte of the image (>1F00): it starts from 0 again.

**GRAM:** run `gramG.bin` menu item 3, then `peek` GROM >6100. It is still `5A`, without running item 3 again, after reopening it, after `load_state`, and after `quit` and a relaunch.

## With `-MCPServer YES` only

Open files with `open -g -a <app> <file>`; read and answer alerts with `alert`. Start with the folder not yet allowed.

1. `junk.bin`: "This doesn't look like a cartridge". Cancel keeps the inserted cartridge; Insert Anyway inserts it.
2. `setC.bin`: the Allow Cartridge Files panel. Cancel: the alert names `setG.bin`.
3. `setC.bin` again, Allow: asks to insert SETG, and loads both files.
4. `pairD.bin`, and Open Recent > `setC.bin`: no folder question.
5. Quit and relaunch: `setC.bin` is back with both files, and nothing is asked.
6. `count.bin` counts at >7100 (32 bits) for as long as it runs. Start it, open it again, `peek` >7100 while the alert is up, then press OK: the count is at least what you read.
7. Cartridges > Open Cartridge…: `.bin` files can be selected and are described in the panel.
