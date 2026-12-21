# NSUI for Mac

A native macOS app that turns Game Boy, Game Boy Color, Game Boy Advance and Nintendo DS ROMs
into installable CIA files for a 3DS with custom firmware, in the spirit of the Windows tool
New Super Ultimate Injector (NSUI). It shares no code with NSUI.

| System | How | What you supply |
|---|---|---|
| GB / GBC | Nintendo's GBC Virtual Console emulator with your ROM in its RomFS | A decrypted GBC Virtual Console title you own (once) |
| GBA | AGB_FIRM: ROM + footer as ExeFS `.code` | Nothing: the template is downloaded (SHA-256 pinned), or import your own GBA VC donor |
| NDS | YANBF forwarder that boots the ROM from the SD card via nds-bootstrap | The ROM on the SD card, plus a one-time SD setup |

## Build

Needs macOS 14+ and the Command Line Tools (Xcode works too).

```bash
scripts/fetch-tools.sh     # makerom, bannertool (built from source), YANBF files → Vendor/tools
scripts/bundle-app.sh      # → dist/NSUI for Mac.app
```

During development: `swift build`, `swift test`, and the CLI:

```bash
swift run injector info game.gba
swift run injector build game.gba -o game.cia
swift run injector verify game.cia
swift run injector gb-template import "donor.cia"
```

`scripts/make-test-roms.py <folder>` writes tiny synthetic ROMs for testing the pipeline.

## One-time setup

**GB/GBC donor.** The Virtual Console emulator is Nintendo's code, so it is not included. On your
3DS, open GodMode9 → `[A:] SYSDATA`/Title manager (HOME → Title manager → `[A:]/[2:]`), pick a
Game Boy Color Virtual Console game you own → *Build CIA (standard)*. Copy the CIA from
`sd:/gm9/out/` to your Mac and import it in Settings → GB/GBC donor. A GBC title is needed: its
emulator also plays Game Boy games.

**NDS forwarders.** Install `bootstrap.cia` (Settings → show in Finder) with FBI, and extract the
[DS Game Forwarder pack](https://github.com/RocketRobz/NTR_Forwarder/releases) to the root of the
SD card. Put each `.nds` at the SD path you enter in the app.

## Credits

The CIA, NCCH, RomFS and AGB_FIRM code is a Swift port of
[ciaGoober](https://github.com/fosterbarnes/ciaGoober) (MIT). See THIRD_PARTY.md.
