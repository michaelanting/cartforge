# Changelog

All notable changes to CartForge (called NSUI for Mac before 0.4.0).

## [Unreleased]

## [0.9.1] - 2026-12-23
### Added
- Game Boy and Game Boy Color: pick the colour of the console on the 3D banner from 25 real Game Boy Color colours, or choose any colour, and see it right away in the 3D preview.
- Game Boy and Game Boy Color: choose the border the game shows when you hold SELECT or START: the donor's own, CartForge's own console front without logos in the console colour, or your own 400 × 240 PNG. The project page shows the top screen as your 3DS will show it. Check a new border on your 3DS before you use it for all your games.

### Changed
- The 3D preview now draws the banner the way the 3DS does (no lighting, with the shine of the console), so colours look closer to the real thing.
- There is one build queue: games you add while CartForge is building wait for their turn (*In the queue*), and can be stopped or removed while they wait.
- A game that is built but could not be copied or sent (no SD card, no 3DS address) shows an error instead of a green check.
- A patch, picture, sound or border that cannot be found (a disk that is not connected) stays in the project and stops the build with a message, instead of being dropped without a word.
- The *Nintendo DS* settings of a game go to the SD card whenever its ROM does, also after a build.

### Fixed
- Saves: the save on your 3DS is never overwritten when it could not be read and backed up first, for example because the Wi-Fi dropped out. Exporting a save to an SD card now also keeps a copy of the save it replaces.
- *Back up all saves* lost a save when two games have the same file name (a GBC and a GBA version).
- Uploading over FTP failed for every file with `[` or `]` in its name, such as `Game [!].nds`.
- A project list that cannot be read is kept as a separate file, with a message, instead of being replaced by an empty list.
- Adding a ROM that was missing when CartForge started brings its project back with all its settings.
- *Stop all* and *Stop* while adding ROMs now stop everything that is waiting, and an update no longer restarts CartForge between two games of a queue.
- The same DS ROM could be copied to the SD card twice at the same time.
- Setting a DS game's options back to *Default* now also resets them on the SD card. Settings you changed on the 3DS itself are left alone.
- A CIA of another game with the same title is no longer shown as this game's CIA or overwritten.
- A QR code that is still open is no longer replaced when a queue finishes.
- Importing a 3D banner without sound no longer keeps the sound of the previous one.
- Damaged or cut-off donors, banners, ROMs and CIAs give an error instead of closing CartForge or making an incomplete CIA.
- CartForge starts faster with many projects, and stays responsive while importing a donor or preparing a save.

## [0.8.1] - 2026-12-22
### Changed
- No changes in the app itself: this release checks that CartForge 0.8.0 can update itself (*CartForge → Check for Updates…*).

## [0.8.0] - 2026-12-22
**From this version on, CartForge updates itself. Install this one by hand one last time** (download the DMG, drag it to Applications, and click *Open Anyway* in System Settings → Privacy & Security if macOS asks).

### Added
- CartForge updates itself: *Check for Updates…* shows what's new and installs the update after you click *Install*, without a trip to GitHub. Updates are signed and only installed when you choose; CartForge never restarts for an update while it is building or sending something to your 3DS. Settings → *General* → *Check for updates automatically* replaces the daily update check.

## [0.7.1] - 2026-12-22

### Changed
- The tabs of the project page sit freely under the header, without a bar around them.

### Fixed
- Box art, title screens and in-game shots that libretro shares between regions (for example a European game using the US image) were saved as a broken file and never shown. They are now fetched properly, and broken files from earlier versions are replaced.

## [0.7.0] - 2026-12-22

### Security
- Releases carry a build provenance attestation (`gh attestation verify`); the release is published by a separate job without signing material, after checking the checksum and the attestation.
- The update check only opens CartForge's own release pages.

### Added
- `injector donor inspect <title.cia>`: the layout of a Virtual Console title (files, sizes, `config.ini` keys, the game file's header) without its contents, the first step towards more systems (NES, Game Gear, SNES).
- **Stop**: while a game builds, uploads or installs, its main button becomes Stop (⌘.); the toolbar offers Stop All. makerom, bannertool and curl are really stopped, a copy to the SD card leaves the old file, and an FBI install stops waiting for the 3DS.
- FBI installs show progress from what the 3DS fetches.
- **Help → Set Up CartForge…**: what each system needs (GBA template, GB/GBC donor, bootstrap.cia and the DS Game Forwarder pack, how CIAs get to the 3DS), with the status the app can see and a button per step. The empty window shows a short version.
- DS projects warn until bootstrap.cia and the Forwarder pack are on the 3DS.

### Changed
- Adding ROMs no longer freezes the window: files are read in the background, one at a time, with a counter and a Stop button in the sidebar; checksums are about 30 times faster (zlib), so large DS ROMs are recognized almost at once.
- The project page is split into tabs under the header (General, Appearance, Options or DS Forwarder, Saves, Advanced), so it is no longer one long form.
- *Open Settings* buttons go straight to the right tab (Templates for the GB/GBC donor, Nintendo DS for the DS setup).
- DS section: clearer row names (*ROM's SD path*, *Copy ROM to the SD card*), a wrong SD path is explained next to the field, and *Default* is explained.
- *Install → Over the network* says when the IP address is missing.
- After a save was put on the 3DS, *Show the previous save in Finder* opens the copy of the save that was there.

### Fixed
- A failed FBI install no longer shows the project as done.
- An FBI install now only counts as done when FBI confirms it; a connection that closes without the confirmation is reported.
- The Mac does not fall asleep while CIAs and ROMs go to the 3DS.

## [0.6.0] - 2026-12-22

### Added
- Settings → *General*: switch off looking up names and art online, and the daily update check, with what each sends where.
- Help menu: CartForge on GitHub, report an issue, 3DS Hacks Guide.
- File → *Forget Missing Projects*: projects whose ROM was not found at launch are kept (for a disk that is not connected) until you forget them.
- Putting a save on the 3DS first copies the save that was there to the Mac (`~/Library/Application Support/CartForge/Overwritten saves`).

### Changed
- Settings → Nintendo DS: one row per step with its own button; the widescreen pack is an optional row.
- Status icons in the project list show the reason in a tooltip and to VoiceOver.
- The action bar says when the chosen after-build route cannot work (no IP address, no SD card).
- The header shows *Unique ID*; *Product code* shows the code the build really uses.
- Quitting during a build or transfer asks first.
- *Build All* says which games it leaves out and why.

### Security
- `bootstrap.cia` is pinned to YANBF v1.6.3 (the version of the bundled forwarder) and checked against its SHA-256 before FBI installs it.
- The DS Game Forwarder pack only writes inside `/_nds/` on the SD card, whatever a future pack contains.
- The file server for FBI uses a random part in every link, drops clients that do not finish a request within 10 seconds, takes at most 8 connections and closes them all when it stops; byte ranges are validated.
- Damaged or crafted donor and banner files (RomFS, CBMD, CGFX, NCCH) give an error instead of crashing or hanging.
- Build: every downloaded tool is checked against a SHA-256; GitHub Actions are pinned by commit; CI needs no `sudo`; pull requests from forks never run on a self-hosted runner; each release has a `SHA256SUMS.txt`.

### Fixed
- **Data safety:** copying to a mounted SD card could delete a whole folder when the SD path ended in `/`. Copies now never replace a folder, stay inside the card and go through a partial file, so a broken-off copy keeps the old file.
- One check for a DS game's SD path, shared by the build, *ROM on SD* and the Build button.
- New projects no longer get the unique ID of another project in the list; a clash blocks the build with an explanation.
- CIA names get the unique ID when the title leaves no usable name (e.g. Japanese titles) or two projects share a title, so one CIA no longer overwrites another.
- A corrupt BPS or UPS patch gives an error instead of crashing the app.
- The project list is saved every 30 seconds and when the app goes to the background, not only on quit.
- Uploads and FTP reads stop after 30 seconds without progress instead of hanging.
- Chosen icon and label art no longer reset after a relaunch.
- Dropping many ROMs at once downloads the No-Intro database once, and a half-written copy can no longer be read.
- *Back Up All Saves* reports a failed zip and games without a valid unique ID.
- The QR sheet explains when too many games do not fit in one code, instead of loading forever.
- *Show CIA in Finder* also after a relaunch; banner and icon drops accept only pictures; *ROM on SD* waits while the same game builds.
- A 3DS address with a stray space works everywhere; downloaded archives and old build folders are cleaned up.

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
