# CartForge architecture

How the code is organized and how a ROM becomes a CIA on a 3DS. For working rules (build commands,
conventions, what not to do) see [AGENTS.md](../AGENTS.md).

## Targets

| Target | Kind | Role |
|---|---|---|
| `InjectorCore` | library | Everything that does not need a UI: ROM parsing, 3DS formats, the build pipeline, art lookup, transfers to the 3DS, saves. No SwiftUI. |
| `CartForge` | app | SwiftUI app (macOS 27). Holds state, shows it, and calls `InjectorCore`. |
| `injector-cli` (`injector`) | CLI | The same pipeline from the command line, for development and debugging. |
| `InjectorCoreTests` | tests | Swift Testing. Pure logic, plus end-to-end builds that skip themselves when tools or templates are missing. A test run keeps its data in a temporary folder (`AppPaths.testSupport`) and only reads the installed templates. |
| `CartForgeTests` | tests | The build queue and the project list, with fake tools. |

External tools are not linked but run as processes from `Contents/Resources/tools/` (fetched into
`Vendor/tools/` by `scripts/fetch-tools.sh`, checksum-pinned): `makerom` (CXI/CIA), `bannertool`
(SMDH, CBMD banner), and YANBF's `forwarder.elf` + `build-cia.rsf` for DS forwarders. `Tools.swift`
finds them.

## From ROM to CIA

```
ROM file ──RomInfo.read──▶ RomInfo (system, game code, titles)
   │                          │
   │                 ArtDatabase.lookup (No-Intro DAT by CRC/serial, libretro thumbnails, GameTDB)
   ▼                          ▼
GameItem (app state) ──job()──▶ BuildJob ──Builder.build──▶ <title>.cia
```

`Builder.build(_ job:)` works in a job folder under `AppPaths.jobs` and differs per system:

| System | How | Key files |
|---|---|---|
| GBA | AGB_FIRM: the ROM plus a 0x360-byte footer (save type, LUT, ghosting) becomes the ExeFS `.code` of a small template (downloaded, commit- and SHA-256-pinned, or imported from the user's own GBA VC title). | `Gba.swift`, `Templates.swift` (`GbaTemplate`) |
| GB/GBC | Nintendo's GBC Virtual Console emulator from a donor CIA the user exports from their own 3DS. The ROM replaces the game in the donor's RomFS (`/rom/…`); `config.ini` and `.patch` are edited; exheader patched for ID and save size. | `Templates.swift` (`GbVcTemplate`), `RomFs.swift`, `Ncch.swift`, `GbOptions.swift`, `Builder.gbCxi` |
| NDS | A YANBF forwarder: a tiny 3DS app whose RomFS holds `path.txt` (the `sd:/…` path of the `.nds`). On the 3DS it starts the ROM with nds-bootstrap (`bootstrap.cia` + the DS Game Forwarder pack in `sd:/_nds/`). | `Builder.swift` (`.nds` case), `DsExtras.swift`, `ForwarderPack.swift` |

Common steps: icon and banner images (`Art.swift`: 2D styles, DS tile, cartridge), `bannertool
makesmdh` and `makebanner`, or a 3D banner (`Banner3D.swift`, `CgfxModel.swift`: a donor's CBMD/CGFX
with the game's art re-encoded into its textures: ETC1/ETC1A4/RGBA8/LA8/L8, Morton tiling, LZ11).
Then `makerom -f cia`. `CiaVerifier.swift` checks a CIA's hashes without a console.

Title ID: `0x00040000_00000000 | uniqueId << 8`. Unique IDs: VC (GB/GBC/GBA) `0xC0000–0xFF3FF`,
DS `0xFF400–0xFF7FF`. `IdRegistry` remembers the ID each game (key `system:gameCode:CRC32`) got, so
a rebuild replaces the installed title instead of adding a second one, and two games never share
an ID.

## Getting it onto the 3DS

| Route | Code | Notes |
|---|---|---|
| FBI remote install | `FbiInstall.swift` | The Mac serves the files over HTTP (`FileServer`: GET/HEAD, Range, random token in every path, 10 s request timeout, max 8 connections) and sends the URL list to FBI on port 5000 (length-prefixed). |
| QR code | `QrInstallView.swift`, `FbiQrSession` | Same server; FBI scans one QR code with all URLs. |
| ftpd | `Network.swift` (`FtpUpload`), `SdAccess.swift` (`FtpAccess`) | `/usr/bin/curl`, argument arrays only, stall timeout 30 s. |
| Mounted SD card | `SdAccess.swift` (`SdCardAccess`) | Never replaces a folder, stays inside the card, copies through a `.part` file. |
| Discovery | `Discovery.swift` | Scans the Mac's /24 for ftpd's `220` greeting on port 5000. |

`SdAccess` is the abstraction for files on the card (put, list, get). Installed titles are read
from `Nintendo 3DS/<ID0>/<ID1>/title/00040000/` (`InstalledTitles` in `DsExtras.swift`).

## Saves

`SaveTransfer.swift` converts emulator saves both ways:
- DS: `.sav`/`.dsv` (DeSmuME footer stripped) to `saves/<rom>.sav` next to the ROM on the card.
- GBA: to the CIA's save chip size, placed as a Checkpoint backup (and in `sd:/gm9/in/` for
  GodMode9's AGBSAVE inject); mGBA's RTC trailer is dropped.
- GB/GBC: to `sav.dat`, as a Checkpoint backup.

Checkpoint folder names follow Checkpoint's own rules (`0x%05X <title>`); an existing folder for the
title is found by its ID prefix. A save that would be overwritten on the card is first copied to
`Overwritten saves/` in the app's support folder.

## The app

- `Models.swift`: `AppModel` (the project list, settings, all actions: build, install, transfers)
  and `GameItem` (one project: ROM, titles, options, art, previews, status, log). Both are
  `@Observable` and `@MainActor`; long work runs in `Task`s and reports back on the main actor.
- `QueueStore.swift`: the project list in `queue.json`; saved every 30 s, when the app goes to the
  background and on quit. Projects whose ROM is missing are kept aside (`unresolved`).
- `ContentView.swift`: window, sidebar (projects grouped by console), toolbar, empty state.
- `GameDetailView.swift`: the project page: `ProjectHero` on top, then one `DetailTab` at a time
  (General, Appearance, Options, Saves, Advanced), and the floating `ActionBar`.
- `SettingsView.swift`: Settings tabs (`SettingsTab` selects one from elsewhere).
- `AppUpdater.swift`: in-app updates with Sparkle (`Contents/Frameworks/Sparkle.framework`). Only
  runs when Info.plist has `SUFeedURL` and `SUPublicEDKey` (set by `bundle-app.sh`); never installs
  on its own and postpones the restart while `AppModel.isBusy`. `scripts/test-update.sh` tests the
  whole update path locally with a separate test build.

## Files on the user's Mac

`~/Library/Application Support/CartForge/` (`AppPaths.support`; a test build from
`scripts/test-update.sh` uses its own folder, named by `CartForgeSupportFolder` in its Info.plist):

| Path | Content |
|---|---|
| `templates/` | GBA template, GB/GBC donor parts, 3D banner donors |
| `art/` | cached DATs and thumbnails |
| `downloads/` | `bootstrap.cia` (pinned version) |
| `jobs/` | build folders (removed after a build; stale ones after a day) |
| `queue.json`, `unique-ids.json`, `checksums.json` | project list, ID registry, CRC cache |
| `Overwritten saves/` | saves copied off the 3DS before they were replaced |

Preferences are in `UserDefaults` (`nl.mlanting.cartforge`). The app was called "NSUI for Mac"
before 0.4.0; `Migration` and `AppPaths.migrateLegacyFolder` move old data once.

## Trust boundaries

- Input files (ROMs, patches, donors, saves) are untrusted: parsers must throw, never trap.
- Downloads: the GBA template and `bootstrap.cia` are hash-pinned; the forwarder pack follows the
  latest release but may only write inside `/_nds/`; build tools are hash-pinned in
  `fetch-tools.sh`.
- The HTTP server answers anyone on the LAN while it runs; the random token in each path is what
  keeps others from fetching files.
- Updates: Sparkle installs only an archive signed with the EdDSA key whose public half is
  `SUPublicEDKey` in the installed app, from a signed feed (`SURequireSignedFeed`), checked before
  it is unpacked. The private key exists only as the secret of the `release` environment (see
  SECURITY.md).
- No Nintendo code or games are in the repository or the app.
