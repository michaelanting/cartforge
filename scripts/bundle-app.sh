#!/bin/bash
# Builds "NSUI for Mac.app" in dist/: the SwiftUI app plus Vendor/tools in Resources/tools.
# Uses Xcode when installed (also when xcode-select points to the Command Line Tools), else the
# Command Line Tools. Run scripts/fetch-tools.sh first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/NSUI for Mac.app"
VERSION="${VERSION:-0.2.0}"

[ -x "$ROOT/Vendor/tools/makerom" ] || { echo "Vendor/tools ontbreekt: draai eerst scripts/fetch-tools.sh" >&2; exit 1; }

if [ -d /Applications/Xcode.app/Contents/Developer ] && [ -z "${DEVELOPER_DIR:-}" ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  unset SDKROOT
fi

cd "$ROOT"
swift build -c release --product NSUIMac
BIN="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/NSUIMac" "$APP/Contents/MacOS/NSUIMac"
cp -R "$ROOT/Vendor/tools" "$APP/Contents/Resources/tools"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY.md" "$APP/Contents/Resources/" 2>/dev/null || true

# App icon: compile the Icon Composer file (Liquid Glass) with Xcode's actool; without Xcode,
# use the prebuilt .icns.
if xcrun --find actool >/dev/null 2>&1; then
  xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$ROOT/.build/icon-info.plist" >/dev/null
else
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>NSUI for Mac</string>
  <key>CFBundleDisplayName</key><string>NSUI for Mac</string>
  <key>CFBundleIdentifier</key><string>nl.mlanting.nsui-mac</string>
  <key>CFBundleExecutable</key><string>NSUIMac</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Om CIA's, ROMs en saves naar je 3DS te sturen (ftpd en FBI).</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
EOF

# Ad-hoc signature, inner tools first, so Gatekeeper on this Mac accepts the bundle.
codesign --force --sign - "$APP/Contents/Resources/tools/makerom" "$APP/Contents/Resources/tools/bannertool"
codesign --force --sign - "$APP"
echo "Klaar: $APP"
