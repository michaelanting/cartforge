# Instructions for AI agents

CartForge is a native macOS 27 SwiftUI app that turns GB/GBC, GBA and NDS ROMs into 3DS CIA files
and sends them to a 3DS with custom firmware. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
for how the code fits together before changing it.

## Hard rules

- **No Nintendo code, firmware, keys or games** in the repository, the app, tests or examples. Users
  supply donors and ROMs they own. Never point anyone to pirated sources (e.g. hShop).
- **Do not change the bytes of a built CIA** (RomFS layout, exheader, ExeFS, banner encoding) unless
  the owner can test the result on a 3DS: there is no emulator check that proves a CIA works.
  `EndToEndTests` and `CiaVerifier` only show it is well-formed.
- **Untrusted input must never crash the app**: ROMs, patches, donor CIAs, banners and saves come from
  users. Check offsets and sizes and throw `InjectorError`; add a test in `SafetyTests.swift`.
- **Never write outside the intended place** on the SD card or the Mac: go through `SdAccess`, refuse
  `..`, and back up what would be overwritten (see `SaveTransfer.put`).
- Commits: no `Co-Authored-By` or other AI attribution lines.

## Build and test

```bash
env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --scratch-path .build-xcode
env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode
scripts/fetch-tools.sh   # once: makerom, bannertool, YANBF files into Vendor/tools (checksum-pinned)
scripts/bundle-app.sh    # → dist/CartForge.app
```

- Use Xcode's toolchain (`DEVELOPER_DIR`) and a scratch path of your own; the Command Line Tools
  lack parts SwiftUI needs. Every `.build*/` folder is git-ignored; never commit one.
- `EndToEndTests` build real CIAs with the installed templates and skip themselves where those are
  missing (CI).

## Checking the app without touching the owner's data

The owner may have CartForge open. Never quit or restart it; run your own instance and stop only
that process.

```bash
CFFIXED_USER_HOME=/tmp/some-home CARTFORGE_SCROLL_TEST=saves \
  dist/CartForge.app/Contents/MacOS/CartForge -ftpHost 192.0.2.1 -afterBuild nothing \
  -SUEnableAutomaticChecks NO
```

- `CFFIXED_USER_HOME` gives the app its own support folder (projects, templates, registry).
  Preferences are not redirected: override them with `-key value` arguments, which are not saved.
  `192.0.2.1` is a documentation address that reaches no device.
- `CARTFORGE_TAB` opens a tab of the project page (`general`, `look`, `options`, `saves`,
  `advanced`); `CARTFORGE_SCROLL_TEST` then scrolls it (`top`, `look`, `saves`, `nds`, `output`).
  Useful for screenshots.
- Builds have the updater (Sparkle, with the real feed). Add `-SUEnableAutomaticChecks NO` to a test
  instance, or build it with `CARTFORGE_UPDATES=0`, so it never offers to replace itself with the
  latest release. Never use the real update key locally; `scripts/test-update.sh` tests updates
  with a throwaway key, its own bundle ID and its own data folder (it opens windows: only with
  the owner's go-ahead).
- To install a new build in `/Applications` without quitting a running copy:
  `ditto dist/CartForge.app /Applications/CartForge.app.new`, remove the old app, then `mv`.

## Conventions

- **Language**: code, comments, docs and commits in English. UI strings are written in Dutch in the
  code (they are the keys) and every key needs an English translation in
  `Resources/Localizable.xcstrings`. A new string without English shows Dutch to English users.
- **Look**: native macOS 27 controls in forms. Liquid Glass only where macOS uses it itself: toolbar,
  sidebar and floating controls (the action bar, the title bubble).
- **State**: `AppModel` and `GameItem` are `@Observable` and `@MainActor`. Long work runs in a `Task`
  and reports back on the main actor; keep blocking file or network work off the main actor.
- **Errors** shown to users say what happened and what to do, in plain words.
- **CHANGELOG.md**: add user-facing changes under `[Unreleased]` (Keep a Changelog). It is also shown
  in the app (Settings → What's New).

## Releases

Move `[Unreleased]` to a version heading, set the default `VERSION` in `scripts/bundle-app.sh`, commit,
then push an annotated tag `vX.Y.Z`. `.github/workflows/release.yml` builds the DMG and publishes it
with `SHA256SUMS.txt`. See README → Releases.

## Where to look

| Task | Start in |
|---|---|
| A build step or CIA format | `Builder.swift`, `Ncch.swift`, `RomFs.swift`, `Gba.swift` |
| Banner and icon art | `Art.swift`, `Banner3D.swift`, `CgfxModel.swift` |
| Recognition and art download | `ArtDatabase.swift`, `Titles.swift` |
| Sending files to the 3DS | `SdAccess.swift`, `Network.swift`, `FbiInstall.swift` |
| Saves | `SaveTransfer.swift` |
| App state and actions | `Sources/CartForge/Models.swift` |
| The project page | `Sources/CartForge/GameDetailView.swift` |
| Proposals not built yet | `proposals/` (local, not in git) |
