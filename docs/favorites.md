# Favorites

`FavoritesModel.swift` (model, prompts, files), `FavoritesView.swift` (menu and window), `MCPFavoritesTool.swift`.

- **Contents.** `Favorite` is a name, an `id` and an `EmulatorSetup`: the settings as a property list, the media files' paths, the console, VDP, cartridge name and the screen's picture. A saved state (`EmulatorSnapshot`) stores the same fields at its top level; `EmulatorStateModel.currentSetup()` makes both and `applySetup` applies both.
- **Which settings.** `EmulatorStateModel.isSaved`: all but `localKeys` and `localPrefixes`. A new setting is included unless it's added there. Sparkle's (`SU`) and the recent files (`Recent`) are left out, of saved states too: before, restoring one replaced the recent lists.
- **Switching** (`apply`). Pauses, waits for the CPU thread to stop, applies the setup, then resets again with the media in, and resumes. It must wait: `resetSystem` runs its `prepare` on the CPU thread while running, and `applySavedSettings` needs the main thread (it crashed there).
- **Media** are the settings' security-scoped bookmarks. They resolve only for the same app on the same Mac, so TiMac Test's favorites have no media in TiMac. Missing files become a warning; files changed since don't, unlike in a saved state.
- **The list** is `Favorites.plist` in Application Support, written after every change. One that can't be read is copied to `Favorites unreadable <time>.plist` before it is replaced.
- **Files.** `.tifavorite` (`com.webdeck.timac.favorite`, exported in `Info.plist`) is one `Favorite` as a binary property list, named as the file is. `Favorite.currentVersion` is its format. Opening one asks first, as its settings may be someone else's (they can turn on `CLIP`, or point the TIPI at another address).
- **Cold start.** A file that starts the app arrives before `applicationDidFinishLaunching`; `performWhenNoModal` waits for `AppDelegate.hasLaunched`, or the alert would hold up the launch (no MCP server, no TIPI). `NSRunningApplication.isFinishedLaunching` is already true then.
- **Quick Look** (`PreviewProvider.stateHTML`) and the window share `SetupSummary`, in `HFDC/` so that the extension compiles it.
