# CartForge

<!-- Static shields.io badges work for a private repo; dynamic ones (latest release, downloads) need a public repo. -->
[![CI](https://github.com/michaelanting/cartforge/actions/workflows/ci.yml/badge.svg)](https://github.com/michaelanting/cartforge/actions/workflows/ci.yml)
[![Release](https://github.com/michaelanting/cartforge/actions/workflows/release.yml/badge.svg)](https://github.com/michaelanting/cartforge/actions/workflows/release.yml)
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

## Features

- A queue: drop several ROMs, edit each, build one or all.
- Recognition by checksum in libretro's No-Intro database; box art, title screen and in-game
  shots from libretro-thumbnails (DS also GameTDB). The official name fills in the title.
- 3D banners: the model of a banner you own (your GBC donor, or a GBA CIA of your own)
  with the game's art and title painted into its textures (ETC1/RGBA encoders).
- DS style (default for DS games): the icon on a white tile with the banner lines below, like the
  HOME Menu shows DSiWare forwarders; the theme shows through.
- 2D banner styles: a drawn cartridge of the system with the art as label, a card, or a full image.
  Own icon, label, banner and banner sound (WAV/OGG).
- GB/GBC: DMG palettes, play a dual-mode GBC game as Game Boy, dimming filter and motion blur
  (written into the donor's `config.ini`).
- GBA: save type (detected), screen LUT, ghosting 0–255.
- IPS patches for GB/GBC and GBA ROMs.
- After a build: upload over ftpd, copy to a mounted SD card, or install straight away with FBI's
  "Remote Install → Receive URLs over the network" (the app serves the CIA over HTTP).
- The `.nds` of a forwarder goes to its SD path (ftpd or SD card).
- The queue and every game's settings are kept between launches; unique IDs are remembered so
  two games never share one.
- Emulator saves: DS saves go next to the ROM in `saves/`; GBA and GB/GBC saves are converted
  and placed as a Checkpoint backup to restore on the console (GBA also in `sd:/gm9/in/`).
  Saves can also be fetched back from the 3DS (ftpd or SD card) as emulator saves.

- English and Dutch: the app follows the Mac's language (other languages get English). Strings live
  in `Resources/Localizable.xcstrings`.

## Build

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
```

`scripts/make-test-roms.py <folder>` writes tiny synthetic ROMs for testing the pipeline.

## One-time setup

**GB/GBC donor.** The Virtual Console emulator is Nintendo's code, so it is not included. On your
3DS, open GodMode9 → `[A:] SYSDATA`/Title manager (HOME → Title manager → `[A:]/[2:]`), pick a
Game Boy Color Virtual Console game you own → *Build CIA (standard)*. Copy the CIA from
`sd:/gm9/out/` to your Mac and import it in Settings → GB/GBC donor. A GBC title is needed: its
emulator also plays Game Boy games.

**NDS forwarders.** In Settings → Nintendo DS: install `bootstrap.cia` with FBI's QR code (the app
downloads it from YANBF's release), and put
the [DS Game Forwarder pack](https://github.com/RocketRobz/NTR_Forwarder/releases) on the SD card
(the app downloads the latest release and copies `_nds/` over ftpd or to a mounted card; existing
`.ini` files are kept). Each game's `.nds` goes to its SD path with "Zet ROM op SD".

## Credits

The CIA, NCCH, RomFS and AGB_FIRM code is a Swift port of
[ciaGoober](https://github.com/fosterbarnes/ciaGoober) (MIT). See THIRD_PARTY.md.

## Releases

Push a version tag to build a release:

```bash
git tag v0.3.0 && git push origin v0.3.0
```

`.github/workflows/release.yml` then fetches the tools, builds the app with version `0.3.0`, packs
`CartForge-0.3.0.dmg` and publishes it as a GitHub release with generated notes. It can also be
started by hand (Actions → Release → Run workflow); that only uploads the DMG as a workflow artifact.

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
Gatekeeper will warn on first launch, so right-click the app → Open (or allow it in System
Settings → Privacy & Security).

Locally, after `scripts/bundle-app.sh`:

```bash
scripts/make-dmg.sh    # → dist/CartForge-<version>.dmg (ad-hoc, not notarized)

# Signed and notarized, with a profile from `xcrun notarytool store-credentials`:
DEVELOPER_ID_APPLICATION="Developer ID Application: Name (TEAMID)" \
  NOTARY_KEYCHAIN_PROFILE=cartforge scripts/make-dmg.sh
```

`VERSION` overrides the version in the DMG name; `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` and
`NOTARY_KEY_PATH` can be used instead of a keychain profile.

## License

MIT, see [LICENSE](LICENSE). Third-party code and tools and their licenses are listed in
[THIRD_PARTY.md](THIRD_PARTY.md); the license texts are in [LICENSES/](LICENSES).
