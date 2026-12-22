# Third-party code and tools

CartForge is MIT-licensed (see `LICENSE`). It builds on the work below; the full license texts are
in `LICENSES/` and are bundled with the app (`Contents/Resources/LICENSES`).

| Component | Use | License | Source |
|---|---|---|---|
| ciaGoober | NCCH/ExeFS/RomFS/GBA footer/template logic, ported to Swift | MIT, © 2026 Foster Barnes (`LICENSES/ciaGoober.txt`) | https://github.com/fosterbarnes/ciaGoober |
| SPICA | Reference for the CGFX model and texture format | Unlicense / public domain (`LICENSES/SPICA.txt`) | https://github.com/gdkchan/SPICA |
| makerom (Project_CTR) | Builds CIA files; bundled binary | MIT, © 3DSGuy, applestash (`LICENSES/makerom.txt`) | https://github.com/3DSGuy/Project_CTR |
| bannertool (carstene1ns fork) | SMDH and banner; built from source, bundled | MIT (`LICENSES/bannertool.txt`) | https://github.com/carstene1ns/3ds-bannertool |
| YANBF forwarder | `forwarder.elf`, `build-cia.rsf`, `dsboot.wav`; bundled | MIT, © lifehackerhansol (`LICENSES/YANBF-forwarder.txt`) | https://github.com/YANBForwarder/YANBF |
| Sparkle 2.11.0 | In-app updates; `Sparkle.framework` bundled (via SwiftPM) | MIT, © Andy Matuschak and others, plus the permissive licenses of the code it includes (bsdiff, sais-lite and others, listed in the file) (`LICENSES/Sparkle.txt`) | https://github.com/sparkle-project/Sparkle |

Downloaded at runtime, on the user's request, and never bundled:

| Component | Use | License | Source |
|---|---|---|---|
| YANBF bootstrap (`bootstrap.cia`) | Starts nds-bootstrap for DS forwarders | GPL-2.0-or-later | https://github.com/YANBForwarder/YANBF |
| DS Game Forwarder pack | `_nds/` files on the SD card | see source | https://github.com/RocketRobz/NTR_Forwarder |
| TWiLight Menu++ `widescreen.pck` | Widescreen patches for DS games | GPL-3.0 | https://github.com/DS-Homebrew/TWiLightMenu |
| vcoven GBA template | GBA Virtual Console template; SHA-256 pinned | see source | https://github.com/vedoot/vcoven |
| libretro-database / libretro-thumbnails, GameTDB | Game recognition and box art | see sources | https://github.com/libretro |

The GB/GBC Virtual Console emulator and 3D banner models are never bundled or downloaded: the user
imports them from titles they own. No ROMs are included.

CartForge is inspired by New Super Ultimate Injector (NSUI) by Asdolo. It is not affiliated with
NSUI, and not affiliated with or endorsed by Nintendo. Nintendo, Game Boy, Nintendo DS and
Nintendo 3DS are trademarks of Nintendo.
