#!/bin/bash
# Builds "CartForge.app" in dist/: the SwiftUI app plus Vendor/tools in Resources/tools.
# Uses Xcode when installed (also when xcode-select points to the Command Line Tools), else the
# Command Line Tools. Run scripts/fetch-tools.sh first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/CartForge.app"
VERSION="${VERSION:-0.7.1}"

[ -x "$ROOT/Vendor/tools/makerom" ] || { echo "Vendor/tools ontbreekt: draai eerst scripts/fetch-tools.sh" >&2; exit 1; }

if [ -d /Applications/Xcode.app/Contents/Developer ] && [ -z "${DEVELOPER_DIR:-}" ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  unset SDKROOT
fi

cd "$ROOT"
swift build -c release --product CartForge
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/CartForge" "$APP/Contents/MacOS/CartForge"
cp -R "$ROOT/Vendor/tools" "$APP/Contents/Resources/tools"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY.md" "$ROOT/CHANGELOG.md" "$APP/Contents/Resources/" 2>/dev/null || true
cp -R "$ROOT/LICENSES" "$APP/Contents/Resources/LICENSES"

# App icon: compile the Icon Composer file (Liquid Glass) with Xcode's actool; without Xcode,
# use the prebuilt .icns.
if xcrun --find actool >/dev/null 2>&1; then
  xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 27.0 --app-icon AppIcon \
    --output-partial-info-plist "$ROOT/.build/icon-info.plist" >/dev/null
else
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# Localizations: the keys in code are the Dutch text. English comes from the String Catalog and is
# the development region, so languages other than Dutch and English get English. Dutch gets a full
# table that maps every key to itself, so Dutch users never fall back to English.
mkdir -p "$APP/Contents/Resources/nl.lproj" "$APP/Contents/Resources/en.lproj"
python3 -I - "$ROOT/Resources/Localizable.xcstrings" "$APP/Contents/Resources/nl.lproj/Localizable.strings" <<'PY'
import json, sys
catalog = json.load(open(sys.argv[1], encoding="utf-8"))
def quote(text):
    return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
with open(sys.argv[2], "w", encoding="utf-8") as out:
    for key in sorted(catalog.get("strings", {})):
        out.write(f'"{quote(key)}" = "{quote(key)}";\n')
PY
if xcrun --find xcstringstool >/dev/null 2>&1; then
  xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" \
    --output-directory "$APP/Contents/Resources" --language en
else
  echo "Let op: xcstringstool ontbreekt (alleen Command Line Tools); de app wordt alleen Nederlands." >&2
fi
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<EOF
"NSLocalNetworkUsageDescription" = "To send CIAs, ROMs and saves to your 3DS (ftpd and FBI).";
EOF

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>CartForge</string>
  <key>CFBundleDisplayName</key><string>CartForge</string>
  <key>CFBundleIdentifier</key><string>nl.mlanting.cartforge</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>nl</string><string>en</string></array>
  <key>CFBundleExecutable</key><string>CartForge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Om CIA's, ROMs en saves naar je 3DS te sturen (ftpd en FBI).</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Game Boy, Game Boy Advance or Nintendo DS ROM</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleTypeExtensions</key>
      <array><string>gb</string><string>gbc</string><string>gba</string><string>nds</string><string>dsi</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
  </array>
</dict>
</plist>
EOF

# Ad-hoc signature, inner tools first, so Gatekeeper on this Mac accepts the bundle.
codesign --force --sign - "$APP/Contents/Resources/tools/makerom" "$APP/Contents/Resources/tools/bannertool"
codesign --force --sign - "$APP"
echo "Klaar: $APP"
