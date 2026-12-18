# Updates

TiMac updates itself with [Sparkle 2](https://sparkle-project.org) (Swift package, MIT). `UpdaterModel` (`TiMac/Models/UpdaterModel.swift`) owns the `SPUStandardUpdaterController`. Sparkle's standard dialog shows the release notes and offers Install, Skip This Version and Remind Me Later; Install downloads, verifies, replaces the app and relaunches it. The Quick Look extension (`TIFilePreview`) is inside the app bundle, so it updates with it.

## In the app

- **Settings > Updates:** Check for updates on launch (`updater.automaticallyChecksForUpdates`, which Sparkle saves; on by default through `SUEnableAutomaticChecks`, so Sparkle never asks; Info.plist reads it from the `TIMAC_UPDATE_CHECKS` build setting, `YES` except in the test build). Checks run at most once a day (`SUScheduledCheckInterval` 86400). Also: Include beta versions (`UpdateIncludeBetas`, off), Check for Updates Now, the last check time and the running version and build.
- **TiMac > Check for Updates…** (`CheckForUpdatesButton`), disabled while a check runs.
- **Automated runs:** with `-MCPServer YES` or `-AutomationMenu YES` the updater isn't started at launch, so no scheduled check opens a dialog. The first manual check starts it.
- **Betas:** feed items with `<sparkle:channel>beta</sparkle:channel>` are offered only with Include beta versions on (`allowedChannels(for:)`).

## Setup (Info.plist, entitlements)

- `SUFeedURL`: `https://raw.githubusercontent.com/webdeck/TiMac/main/appcast.xml`, the `appcast.xml` at the repo root on `main`. It's a raw file, not a release asset, so one feed holds both release and beta items. The repository must be public.
- `SUPublicEDKey`: the public half of the EdDSA key that signs each DMG. The private half is in the login keychain of the Mac that publishes. Lose it and installed copies can't verify new updates.
- `SUEnableInstallerLauncherService` YES and the `-spks`/`-spki` mach-lookup exceptions in `TiMac.entitlements` let the sandboxed app hand the install to Sparkle's installer. `network.client` was already there, so there's no downloader service.

Sparkle's tools (`generate_keys`, `generate_appcast`, `sign_update`) come with the package, in `~/Library/Developer/Xcode/DerivedData/TiMac-*/SourcePackages/artifacts/sparkle/Sparkle/bin`. Run `generate_keys` once to make the key and print the public key. `generate_keys -p` prints it again later, and `generate_keys -x <file>` exports the private key for a backup.

## Testing without publishing

The launch argument `-SUFeedURL <url>` replaces Info.plist's feed for that launch, so a local server can serve a test feed. Steps in `tests/updates/`. Tested 2026-12-05: 1.0 updated itself to a notarized 1.0.1b1 and relaunched. The beta was hidden until Include beta versions was on.

## Making a release

Once per Mac: store the notarization credentials in the keychain as the profile `TiMac-notary`. It asks for an app-specific password (appleid.apple.com > Sign-In and Security > App-Specific Passwords). Without it `make-dmg.sh` stops at "No Keychain password item found for profile".

```sh
xcrun notarytool store-credentials TiMac-notary --apple-id <Apple ID> --team-id <Team ID>
```

1. Bump `MARKETING_VERSION`, and bump `CURRENT_PROJECT_VERSION` too. Sparkle compares the build number, so a release without a higher one isn't offered.
2. `NOTARY_PROFILE=TiMac-notary tools/make-dmg.sh` (the update must be notarized).
3. Write the release notes in `build/release/TiMac-<version>.md`.
4. `tools/publish-update.sh build/release/TiMac-<version>.dmg` (add `--beta` for a beta). It signs the DMG, adds it to `appcast.xml` with the notes, and prints the next two commands: `gh release create v<version> …` (the feed's download URL is `releases/download/v<version>/TiMac-<version>.dmg`) and the commit and push of `appcast.xml`. Upload the DMG before you push the feed.
