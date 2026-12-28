# Zipped tapes

Needs the test build (`tools/build-test-app.sh`), the MCP server and `-AutomationMenu YES`. In a folder outside the repository, zip a tape from `tapes` as below, then grant the folder with `open -g -a <app> <folder>`. Note the zips' SHA-1s first.

| Zip | `open` gives |
|---|---|
| One `.wav` and a text file | Inserted in the first empty deck, "(read-only)", with the tape's length |
| The same, stored (`zip -0`), named `.ZIP` | The same |
| Made by the Finder or `ditto -c -k --sequesterRsrc` (has `__MACOSX/._*.wav`) | The same |
| No `.wav` | "The ZIP archive has no WAV file." |
| Two `.wav` files | "The ZIP archive has 2 WAV files. Unzip it and insert the one you want." |
| Cut short | "The file is not a ZIP archive." |

1. Tapes > CS1: **Record** is disabled, Play isn't.
2. In TI BASIC, `OLD CS1` from a zipped tape: DATA OK, and `LIST` shows the program (about 2 minutes).
3. `quit` and relaunch: the zipped tape is back in its deck, stopped at 0:00.
4. The zips' SHA-1s haven't changed.
5. Relaunched without `-AutomationMenu`, Tapes > CS1 > Insert Tape…: zips can be picked, `.bin` files are gray, and Insert puts the zip in CS1.
