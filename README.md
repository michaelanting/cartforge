# NSUI for Mac

A native macOS app that turns Game Boy, Game Boy Color, Game Boy Advance and Nintendo DS ROMs
into installable CIA files for a 3DS with custom firmware, in the spirit of the Windows tool
New Super Ultimate Injector (NSUI). It shares no code with NSUI.

| System | How | What you supply |
|---|---|---|
| GB / GBC | Nintendo's GBC Virtual Console emulator with your ROM in its RomFS | A decrypted GBC Virtual Console title you own (once) |
| GBA | AGB_FIRM: ROM + footer as ExeFS `.code` | Nothing: the template is downloaded (SHA-256 pinned), or import your own GBA VC donor |
| NDS | YANBF forwarder that boots the ROM from the SD card via nds-bootstrap | The ROM on the SD card, plus a one-time SD setup |

## Features

- A queue: drop several ROMs, edit each, build one or all.
- Recognition by checksum in libretro's No-Intro database; box art, title screen and in-game
  shots from libretro-thumbnails (DS also GameTDB). The official name fills in the title.
- 3D banners: the model of a banner you own (your GBC donor, or a GBA CIA of your own) or YANBF's
  open DS model, with the game's art and title painted into its textures (ETC1/RGBA encoders).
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

## Build

Needs macOS 26+ and the Command Line Tools; Xcode is used when installed (it also compiles the
Liquid Glass app icon).

```bash
scripts/fetch-tools.sh     # makerom, bannertool (built from source), YANBF files → Vendor/tools
scripts/bundle-app.sh      # → dist/NSUI for Mac.app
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

**NDS forwarders.** In Settings → Nintendo DS: install `bootstrap.cia` with FBI's QR code, and put
the [DS Game Forwarder pack](https://github.com/RocketRobz/NTR_Forwarder/releases) on the SD card
(the app downloads the latest release and copies `_nds/` over ftpd or to a mounted card; existing
`.ini` files are kept). Each game's `.nds` goes to its SD path with "Zet ROM op SD".

## Credits

The CIA, NCCH, RomFS and AGB_FIRM code is a Swift port of
[ciaGoober](https://github.com/fosterbarnes/ciaGoober) (MIT). See THIRD_PARTY.md.
