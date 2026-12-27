# Updates

Sparkle self-update from 1.0 to a beta, against a local feed so nothing is published (`docs/updates.md`). Needs the EdDSA private key in the login keychain and the `TiMac-notary` notarytool profile.

## Setup

1. `tools/make-dmg.sh` (no `NOTARY_PROFILE`) at the current version. Copy `build/release/export/TiMac.app` to `~/Applications/TiMacUpdateTest/`.
2. Set `MARKETING_VERSION` to a beta (for example `1.0.1b1`) and `CURRENT_PROJECT_VERSION` one higher, in all four places in the project file. Run `NOTARY_PROFILE=TiMac-notary tools/make-dmg.sh`, then `git checkout TiMac.xcodeproj/project.pbxproj`.
3. In a scratch folder: copy the beta DMG and a `TiMac-<version>.md` of notes, then run Sparkle's `generate_appcast --channel beta --embed-release-notes --download-url-prefix http://127.0.0.1:8765/ <folder>`.
4. `python3 -m http.server 8765 --bind 127.0.0.1 --directory <folder>`.
5. Quit any other TiMac. `open -a ~/Applications/TiMacUpdateTest/TiMac.app --args -SUFeedURL http://127.0.0.1:8765/appcast.xml` (the argument overrides Info.plist's feed for this launch).

## 1. Betas hidden by default

TiMac > Check for Updates… with Include beta versions off. Expected: "You're up to date!".

## 2. Beta offered and installed

1. Settings > Updates: turn on Include beta versions, then Check for Updates Now. Expected: the update dialog shows the beta, its notes, and Skip This Version, Remind Me Later and Install Update.
2. Install Update, then Install and Relaunch. Expected: the app quits and relaunches. The Updates tab shows the beta version and build. The copy's `Info.plist` and its `TIFilePreview.appex` have the new version, `codesign --verify --deep --strict` passes, and `spctl -a -vv` says `Notarized Developer ID`.

## Cleanup

Turn Include beta versions off (it's saved in the shared container), quit, stop the server. Delete `~/Applications/TiMacUpdateTest` when done.

Last run 2026-12-05: 1.0 (1) to 1.0.1b1 (2), all as expected.

Run 2026-12-26 by hand, from the public feed: 2.0b2 (13) to 2.0b3 (14), worked.
