# Changelog

All notable changes to CartForge (called NSUI for Mac before 0.4.0).

## [0.5.1] - 2026-12-22

### Changed
- Settings → Nintendo DS: the setup buttons follow the order of the steps; the widescreen pack is marked optional.
- The README explains what you need, how to install the app and a quick start.

### Fixed
- Sub-labels under a game's settings all start with a capital letter.

## [0.5.0] - 2026-12-22

### Added
- Projects (formerly the queue) are grouped by console; fold groups away, build a whole group from its header's menu, or switch grouping off in View → *Group by Console* (⌃⌘G).
- A project header with the game's cover in high quality (GameTDB HQ covers for DS games) over a blurred backdrop, with the game's facts at a glance: game code, region, title ID, size, GBA save type, whether a CIA is built and whether it is on your 3DS.

### Changed
- The title sits in its own glass bubble in the toolbar, without a band behind it; the header runs up to the top of the window and scrolls away with the page.
- The HOME Menu preview (banner and icon) moved to the top of the Appearance section.

### Fixed
- The "on your 3DS" badge stayed accent-colored on the selected row and could not be seen.

## [0.4.1] - 2026-12-22

### Fixed
- *Check What's on Your 3DS* and Checkpoint lookups over ftpd: ftpd lists full paths, which the app did not expect.
- Checkpoint backups go to the folder where Checkpoint itself made backups, also when an older build left a twin folder with another "é" spelling.
- No false "ID already used" warning for the same game under an older file name.

## [0.4.0] - 2026-12-22

### Changed
- **Renamed to CartForge.** Settings, queue, templates and IDs carry over from NSUI for Mac.
- `bootstrap.cia` (GPL-2) is no longer bundled: the app downloads it from YANBF's release when you install it.
- Third-party license texts are included in the app and in `LICENSES/`.

## [0.3.0] - 2026-12-22

### Added
- **English** user interface; the app follows the Mac's language (Dutch or English).
- **BPS and UPS patches** next to IPS, checked against the ROM's checksum.
- **Progress bar** while CIAs and ROMs go to the 3DS (ftpd or SD card).
- **Find my 3DS**: scans the network for ftpd.
- **Folders of ROMs**: drop a folder; the same game is added only once.
- **Defaults per system** (banner style, GBA screen and ghosting, GB palette), also via *Save as default*.
- **Installed titles**: see which games are on your 3DS and get a warning when an ID is taken.
- **DS game settings** for nds-bootstrap: mode, CPU, VRAM and widescreen.
- **Widescreen pack** from TWiLight Menu++ to the SD card.
- **Back up all saves** as one zip.
- **Open With** for ROMs and folders, **Build All** (⇧⌘B) and *Rebuild* after a template change.
- **Update check** against GitHub releases.
- **Release workflow** (DMG) and **CI** on GitHub, end-to-end tests with the real tools.

### Changed
- Unique IDs follow the ROM's contents, so a renamed copy keeps its ID.
- Checkpoint backups go into the title's existing Checkpoint folder.
- Readable save steps with a Checkpoint/GodMode9 choice, and a colored log.

### Fixed
- Titles with "é" showed as "Poke?mon" on some 3DS tools.
- Toolbar buttons kept their round shape; the ghosting slider lost its tick line.
- YANBF's flat plane is no longer offered as a 3D banner.

## [0.2.0] - 2026-12-21

### Added
- Queue with sidebar, HOME Menu preview, floating Liquid Glass action bar and log inspector.
- ROM recognition in the No-Intro database with box art, title screens and official titles.
- Banner styles: 3D (from your own banner donor), DS, cartridge, card and image; rotating 3D preview.
- GB/GBC palettes and screen options, GBA ghosting, IPS patches, custom banner sound.
- Install with FBI (network or QR code), upload over ftpd or copy to the SD card.
- DS ROMs and the DS Game Forwarder pack to the SD card from the app.
- Emulator saves to and from the 3DS (DS, Checkpoint, GodMode9).
- Liquid Glass app icon.

## [0.1.0] - 2026-12-21

### Added
- First version: GB/GBC Virtual Console (own donor), GBA Virtual Console (AGB_FIRM) and NDS forwarders (YANBF) as installable CIAs.
