#!/bin/bash
# Builds "CartForge.app" in dist/: the SwiftUI app plus Vendor/tools in Resources/tools.
# Uses Xcode when installed (also when xcode-select points to the Command Line Tools), else the
# Command Line Tools. Run scripts/fetch-tools.sh first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/CartForge.app"
VERSION="${VERSION:-0.9.0}"

# In-app updates (Sparkle). The private key is only a GitHub Actions secret (SECURITY.md); the
# public key below is not secret. Empty until the release key exists: the app then gets no
# updater keys. SPARKLE_PUBLIC_KEY and SPARKLE_FEED_URL override both for local update tests;
# CARTFORGE_UPDATES=0 builds an app that never looks for updates (test instances).
RELEASE_PUBLIC_KEY="Z5HZRh2fJvYZBtI+qBM4+osAiZXuMonHXAaY/zLb5Ac="
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-$RELEASE_PUBLIC_KEY}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-https://github.com/michaelanting/cartforge/releases/latest/download/appcast.xml}"
# For scripts/test-update.sh only: another bundle ID (own preferences and caches) and data folder.
BUNDLE_ID="${CARTFORGE_BUNDLE_ID:-nl.mlanting.cartforge}"
SUPPORT_FOLDER="${CARTFORGE_SUPPORT_FOLDER:-}"
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "CARTFORGE_BUNDLE_ID has odd characters" >&2; exit 1; }
[[ -z "$SUPPORT_FOLDER" || "$SUPPORT_FOLDER" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]*$ ]] || { echo "CARTFORGE_SUPPORT_FOLDER must be a plain folder name" >&2; exit 1; }
# A release without the key would have no update check at all.
if [[ "${GITHUB_REF:-}" == refs/tags/v* ]] && [ -z "$SPARKLE_PUBLIC_KEY" ] && [ "${CARTFORGE_UPDATES:-1}" != "0" ]; then
  echo "A release needs the updater's public key: set RELEASE_PUBLIC_KEY in scripts/bundle-app.sh" >&2
  exit 1
fi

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

# Sparkle.framework: ditto keeps its symlinks. The XPC services are only for sandboxed apps
# (Sparkle's docs allow removing them); Autoupdate and Updater.app stay.
mkdir -p "$APP/Contents/Frameworks"
SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$BIN/Sparkle.framework" "$SPARKLE_FW"
for part in XPCServices Headers PrivateHeaders Modules; do   # headers are only for building
  rm -rf "$SPARKLE_FW/Versions/B/$part" "$SPARKLE_FW/$part"
done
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

# Updater keys only with a public key and unless switched off. Checked so nothing odd ends up in
# the plist: a raw Ed25519 key in base64, and an https feed (http only on 127.0.0.1, for tests).
UPDATE_PLIST=""
if [ "${CARTFORGE_UPDATES:-1}" != "0" ] && [ -n "$SPARKLE_PUBLIC_KEY" ]; then
  [[ "$SPARKLE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "SPARKLE_PUBLIC_KEY is no Ed25519 public key" >&2; exit 1; }
  case "$SPARKLE_FEED_URL" in
    https://*|http://127.0.0.1:*) ;;
    *) echo "SPARKLE_FEED_URL must be https (or http://127.0.0.1 for tests)" >&2; exit 1 ;;
  esac
  [[ "$SPARKLE_FEED_URL" =~ ^[A-Za-z0-9:/._~%-]+$ ]] || { echo "SPARKLE_FEED_URL has odd characters" >&2; exit 1; }
  UPDATE_PLIST="  <key>SUFeedURL</key><string>$SPARKLE_FEED_URL</string>
  <key>SUPublicEDKey</key><string>$SPARKLE_PUBLIC_KEY</string>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SUAllowsAutomaticUpdates</key><false/>"
  if [[ "$SPARKLE_FEED_URL" == http://127.0.0.1:* ]]; then
    UPDATE_PLIST+="
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>"
  fi
fi

if [ -n "$SUPPORT_FOLDER" ]; then
  UPDATE_PLIST+="
  <key>CartForgeSupportFolder</key><string>$SUPPORT_FOLDER</string>"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>CartForge</string>
  <key>CFBundleDisplayName</key><string>CartForge</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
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
$UPDATE_PLIST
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

# Ad-hoc signature, inside out and without --deep, so Gatekeeper on this Mac accepts the bundle.
# Autoupdate and Updater.app keep Sparkle's own ad-hoc signature; the framework is re-signed
# because the XPC services were removed (its hardened-runtime flag is kept). The app itself has
# no hardened runtime: with library validation an ad-hoc app cannot load Sparkle.
codesign --force --sign - "$APP/Contents/Resources/tools/makerom" "$APP/Contents/Resources/tools/bannertool"
codesign --force --sign - --preserve-metadata=entitlements,flags "$SPARKLE_FW"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Klaar: $APP"
