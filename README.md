# CartForge

[![Latest release](https://img.shields.io/github/v/release/michaelanting/cartforge)](https://github.com/michaelanting/cartforge/releases/latest)
[![CI](https://github.com/michaelanting/cartforge/actions/workflows/ci.yml/badge.svg)](https://github.com/michaelanting/cartforge/actions/workflows/ci.yml)
[![Release](https://github.com/michaelanting/cartforge/actions/workflows/release.yml/badge.svg?event=push)](https://github.com/michaelanting/cartforge/actions/workflows/release.yml)
![macOS 27+](https://img.shields.io/badge/macOS-27%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![Systems: GB · GBC · GBA · NDS](https://img.shields.io/badge/systems-GB%20%C2%B7%20GBC%20%C2%B7%20GBA%20%C2%B7%20NDS-8A2BE2)
![3DS CFW](https://img.shields.io/badge/3DS-CFW-D12228?logo=nintendo3ds&logoColor=white)

A native macOS app that turns Game Boy, Game Boy Color, Game Boy Advance and Nintendo DS ROMs
into installable CIA files for a 3DS with custom firmware. It is inspired by the Windows tool
New Super Ultimate Injector (NSUI), shares no code with it and is not affiliated with NSUI.

> **No games included.** CartForge contains no ROMs and no Nintendo software. Use games you own,
> dumped from your own cartridges or consoles. CartForge is not affiliated with or endorsed by
> Nintendo; Nintendo, Game Boy, Nintendo DS and Nintendo 3DS are trademarks of Nintendo.

| System | How | What you supply |
|---|---|---|
| GB / GBC | Nintendo's GBC Virtual Console emulator with your ROM in its RomFS | A decrypted GBC Virtual Console title you own (once) |
| GBA | AGB_FIRM: ROM + footer as ExeFS `.code` | Nothing: the template is downloaded (SHA-256 pinned), or import your own GBA VC donor |
| NDS | YANBF forwarder that boots the ROM from the SD card via nds-bootstrap | The ROM on the SD card, plus a one-time SD setup |

## What you need

- A Mac with macOS 27 or later.
- A 3DS or 2DS with custom firmware (Luma3DS, see [3ds.hacks.guide](https://3ds.hacks.guide)) and
  [FBI](https://db.universal-team.net/3ds/fbi) to install CIAs.
- Optional: [ftpd](https://github.com/mtheall/ftpd) on the 3DS, so the app can send files over Wi-Fi
  instead of through the SD card.
- Your own ROMs, and for GB/GBC a donor title (see [One-time setup](#one-time-setup)).

## Install

Download `CartForge-<version>.dmg` from [Releases](https://github.com/michaelanting/cartforge/releases/latest)
and drag CartForge to Applications. The app is not notarized, so macOS blocks it the first time:
open it once, then go to System Settings → Privacy & Security, click **Open Anyway** next to
CartForge and confirm. (Right-click → Open no longer skips this since macOS 15.)

After that, CartForge updates itself: *CartForge → Check for Updates…* (or the daily check) shows
what's new and installs the update when you click *Install Update*. Updates are signed; CartForge
refuses an update with a wrong signature and never restarts while it is building or sending to
your 3DS. You only need **Open Anyway** for the first install.

To check the download, put it next to `SHA256SUMS.txt` from the same release and run
`shasum -a 256 -c SHA256SUMS.txt`. To check that GitHub's release workflow built it (from 0.7.0 on),
with the GitHub CLI: `gh attestation verify CartForge-<version>.dmg -R michaelanting/cartforge`.

**Privacy.** To find names and art, CartForge sends the game's name (and for DS games its game
code) to libretro's thumbnail repository on GitHub and to GameTDB; it asks GitHub once a day for
the update feed (`appcast.xml`; Sparkle sends no system profile). Both can be switched off in
Settings → General. Nothing else leaves your Mac except what
you send to your own 3DS.

## Quick start

1. Drop ROMs or a folder of ROMs on the window. The app recognizes each game and fetches its art.
2. Check the title and banner; the defaults are usually right.
3. Click **Build CIA**.
4. Install it: send it to FBI over the network (**Install**), show a QR code for FBI, or copy it to
   the SD card. Set what happens after a build in Settings → 3DS Connection.

DS games need a one-time setup first, and their `.nds` must be on the SD card (**ROM on SD**).
**Help → Set Up CartForge…** shows what each system needs and what is done.

## Features

- A project list grouped by console: drop several ROMs or folders, edit each, build one, a console
  or all. Projects and settings are kept between launches.
- Recognition by checksum in libretro's No-Intro database; box art, title screen and in-game
  shots from libretro-thumbnails (DS also GameTDB HQ covers). The official name fills in the title.
- Banners: a 3D banner from a donor you own with the game's art painted in; the DS style (icon on
  a white tile, like DSiWare forwarders); a drawn cartridge, a card or a full image. Own icon,
  label, banner and banner sound (WAV/OGG).
- GB/GBC: DMG palettes, play a dual-mode GBC game as Game Boy, dimming filter and motion blur.
- GBA: save type (detected), screen color correction, ghosting.
- DS: per-game nds-bootstrap settings (DSi mode, CPU/VRAM boost, widescreen).
- IPS, BPS and UPS patches, checked against the ROM.
- Installing: FBI remote install over the network or by QR code, upload over ftpd, or copy to a
  mounted SD card. *Check What's on Your 3DS* shows which games are installed.
- Saves: bring emulator saves to the 3DS (DS: next to the ROM; GBA and GB/GBC: as a Checkpoint
  backup, GBA also for GodMode9), fetch them back as emulator saves, or back up all saves at once.
- English and Dutch: the app follows the Mac's language (other languages get English). Strings live
  in `Resources/Localizable.xcstrings`.

## Build from source

Needs macOS 27+ and the Command Line Tools; Xcode is used when installed (it also compiles the
Liquid Glass app icon).

```bash
scripts/fetch-tools.sh     # makerom, bannertool (built from source), YANBF files → Vendor/tools
scripts/bundle-app.sh      # → dist/CartForge.app
```

During development: `swift build`, `swift test`, and the CLI:

```bash
swift run injector info game.gba
swift run injector build game.gba -o game.cia --art
swift run injector preview game.gba /tmp/preview --art
swift run injector verify game.cia
swift run injector fbi-install game.cia --host 192.168.1.42
swift run injector gb-template import "donor.cia"
swift run injector donor inspect "title.cia"   # layout of a VC title, for supporting more systems
```

`scripts/make-test-roms.py <folder>` writes tiny synthetic ROMs for testing the pipeline.

## One-time setup

**GB/GBC donor.** The Virtual Console emulator is Nintendo's code, so it is not included. You need
a Game Boy Color Virtual Console game you bought, exported once from your own 3DS:

1. Open GodMode9, press HOME → *Title manager* → `[A:] SYSNAND SD`.
2. Pick the GBC game → *Manage Title…* → *Build CIA (standard)*.
3. Copy the CIA from `sd:/gm9/out/` to your Mac and import it in Settings → Templates.

A GBC title is needed: its emulator also plays Game Boy games. GBA needs no donor.

**NDS forwarders.** A DS CIA is a small forwarder that starts the `.nds` from the SD card with
nds-bootstrap. In Settings → Nintendo DS:

1. Install `bootstrap.cia` with FBI's QR code (the app downloads it from YANBF's release).
2. Put the [DS Game Forwarder pack](https://github.com/RocketRobz/NTR_Forwarder/releases) on the SD
   card (the app downloads it and copies `_nds/` over ftpd or to a mounted card; existing `.ini`
   files are kept).
3. Per game: put the `.nds` on its SD path with **ROM on SD**, or let the app do it after each build.

## Credits

The CIA, NCCH, RomFS and AGB_FIRM code is a Swift port of
[ciaGoober](https://github.com/fosterbarnes/ciaGoober) (MIT). See THIRD_PARTY.md.

## Releases

1. Move `[Unreleased]` in `CHANGELOG.md` to a new version heading and set the default `VERSION` in
   `scripts/bundle-app.sh`.
2. Commit, then push an annotated version tag:

```bash
git tag -a v0.5.0 -m "CartForge 0.5.0" && git push origin v0.5.0
```

`.github/workflows/release.yml` then fetches the tools, builds the app with version `0.5.0`, packs
`CartForge-0.5.0.dmg` and the update archive `CartForge-0.5.0.zip`, and takes the release notes
from the `## [0.5.0]` block in `CHANGELOG.md` (the run fails without one). The `sign-update` job
waits for your approval (Actions → the run → Review deployments): it runs in the `release`
environment, the only place with the secret `SPARKLE_ED_PRIVATE_KEY`, signs the zip and writes
the signed `appcast.xml`. The `publish` job then publishes the release with the DMG, the zip,
`SHA256SUMS.txt` and `appcast.xml`; installed copies of CartForge find the update through
`releases/latest/download/appcast.xml`. Always release through the workflow: a release without
`appcast.xml` breaks the update check. A tag with a hyphen (`v1.0.0-rc.1`) becomes a pre-release,
which the update check skips. The workflow can also be started by hand (Actions → Release → Run
workflow); that only uploads the DMG and the zip as a workflow artifact.

The app needs the macOS 27 SDK. If GitHub's `macos-latest` image lacks it, set the repository
variable `MACOS_RUNNER` to a runner label that has it (for example a self-hosted Mac). The newest
Xcode in `/Applications` is used.

Signing and notarization are optional and enabled by these repository secrets:

| Secret | Contents |
|---|---|
| `DEVELOPER_ID_CERT_P12` | Your "Developer ID Application" certificate and private key, exported from Keychain Access as `.p12`, base64-encoded: `base64 -i cert.p12 \| pbcopy` |
| `DEVELOPER_ID_CERT_PASSWORD` | The password of that `.p12` |
| `NOTARY_KEY_ID` | Key ID of an App Store Connect API key (Users and Access → Integrations) |
| `NOTARY_ISSUER_ID` | Issuer ID shown above that key list |
| `NOTARY_KEY_P8` | The downloaded `AuthKey_<id>.p8`, base64-encoded: `base64 -i AuthKey_XXXX.p8 \| pbcopy` |

With the certificate the tools, the app and the DMG are signed with the hardened runtime; with the
API key as well the DMG is notarized and stapled. Without them the app keeps its ad-hoc signature:
Gatekeeper blocks the first launch until the user clicks **Open Anyway** in System Settings →
Privacy & Security.

Locally, after `scripts/bundle-app.sh`:

```bash
scripts/make-dmg.sh    # → dist/CartForge-<version>.dmg (ad-hoc, not notarized)

# Signed and notarized, with a profile from `xcrun notarytool store-credentials`:
DEVELOPER_ID_APPLICATION="Developer ID Application: Name (TEAMID)" \
  NOTARY_KEYCHAIN_PROFILE=cartforge scripts/make-dmg.sh
```

`VERSION` overrides the version in the DMG name; `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` and
`NOTARY_KEY_PATH` can be used instead of a keychain profile.

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the code is organized.
- [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md): how to work on it (people and AI agents).
- [SECURITY.md](SECURITY.md): reporting security problems.
- [CHANGELOG.md](CHANGELOG.md): what changed per version.

## License

MIT, see [LICENSE](LICENSE). Third-party code and tools and their licenses are listed in
[THIRD_PARTY.md](THIRD_PARTY.md); the license texts are in [LICENSES/](LICENSES).
