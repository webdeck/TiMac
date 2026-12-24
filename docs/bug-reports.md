# Bug reports

**Help > Report a Bug…** opens the `bugReport` window (`Views/BugReportView.swift`); the work is in `Models/BugReport.swift`.

## Flow

1. The window pauses the CPU on appear and resumes it on close if it was running, so the saved state is the moment of the bug (`EmulatorStateModel.save(to:)` needs the CPU paused).
2. *What happened* and *Steps to reproduce* need at least `BugReport.minimumLength` (20) characters each before **Save Report…** is enabled. *What did you expect* is optional.
3. A save panel (through `Automation.run`, so automation picks the default name in its folder) asks for `TiMac-bug-<local date-time>.zip`.
4. The files are written to a temporary folder. Media hashing and zipping run on a background task. The zip is made by `NSFileCoordinator` with `.forUploading`, so there is no zip writer (`ZipArchive.swift` only reads).
5. Then GitHub's new-issue page for `webdeck/TiMac` opens, with the title (first line of *What happened*) and the body (`report.md` without the media table, cut at 6000 characters) filled in. It asks the user to drag in the zip. No GitHub token is involved.

## Zip contents

| File | Holds |
|---|---|
| `report.md` | The three fields, TiMac version, macOS, Mac model/CPU/arch (Rosetta noted), console, VDP, cartridge, PC, which ROM sets are found, and a media table (slot, file name, size, SHA-1) |
| `state.tistate` | The whole machine (unless the checkbox is off). It refers to media by path, like any saved state |
| `screen.png` | The latest frame |
| `emulator.txt` | `AutomationStateView.stateText` (the MCP `state` text) |
| `settings.txt` | Every stored setting but `NS…` keys (one not listed is at its default). Bookmarks show only `set`, paths (recent files, serial connections, printer output) only the file's name, and the key maps only the Mac keys that differ from the default |
| `log.txt` | The last 2000 lines of stdout and stderr (`LogRing`, below) |
| `disk-commands.txt` | `DiskCommandLog`, when not empty |
| `logs/` | The last 64 KB of each swift-log file in the container's `Library/Logs` written since launch |
| `crashes/` | The newest 5 of macOS's crash reports (`TiMac-*.ips`) for this bundle ID, from `~/Library/Logs/DiagnosticReports` and its `Retired` folder. The sandbox needs the read-only exception for that folder in `TiMac.entitlements` |

Media contents never go in the zip: cartridge, disk and tape images are often copyrighted. Match them by SHA-1.

## Privacy

Text files replace the home folder (the real one and the sandbox container's) with `~`. The crash reports' `\/` is written as `/` first, so the replacement finds the paths; they keep macOS's anonymous `crashReporterKey`. The `.tistate` still has full media paths; the window says the report holds file names.

## LogRing

`LogRing.shared.start()` runs first in `TiMacApp.init`. It points stdout and stderr at pipes (with stdout line-buffered). A thread per pipe copies the output to the original descriptor, so Xcode's console and `open` redirection still work, and keeps time-stamped lines. Every existing `print` is captured with no call-site changes.
