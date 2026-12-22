# Contributing

Thanks for helping. A few things keep CartForge useful and safe:

- **No games, no Nintendo code.** Do not add ROMs, donor titles, firmware, keys or anything
  extracted from them, not even in tests. Tests use synthetic ROMs (`scripts/make-test-roms.py`).
- **Build and test** with Xcode's toolchain:
  ```bash
  scripts/fetch-tools.sh
  env -u SDKROOT DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --scratch-path .build-xcode
  ```
- **Changes to what ends up in a CIA** need a test on a real 3DS. Say in the pull request what you
  tested and on which model.
- **UI text** is written in Dutch in the code and needs an English translation in
  `Resources/Localizable.xcstrings`.
- **Changelog**: add a line under `[Unreleased]` in `CHANGELOG.md` for anything a user would notice.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the code is organized, and
[AGENTS.md](AGENTS.md) lists the working rules (they apply to people too).
