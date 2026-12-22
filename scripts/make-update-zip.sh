#!/bin/bash
# Packs dist/CartForge.app into dist/CartForge-<version>.zip, the archive Sparkle downloads for an
# update. Run after scripts/make-dmg.sh, which may re-sign the app with a Developer ID.
#
# Optional environment:
#   VERSION   version in the zip name (default: CFBundleShortVersionString of the app)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/CartForge.app"

[ -d "$APP" ] || { echo "Not found: $APP (run scripts/bundle-app.sh first)" >&2; exit 1; }
codesign --verify --strict "$APP"

if [ -z "${VERSION:-}" ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
fi
BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
# Sparkle compares the appcast's sparkle:version with CFBundleVersion: they must be the same.
[ "$BUNDLE_VERSION" = "$VERSION" ] || { echo "CFBundleVersion $BUNDLE_VERSION is not $VERSION" >&2; exit 1; }

ZIP="$ROOT/dist/CartForge-$VERSION.zip"
rm -f "$ZIP"
# --keepParent: the zip holds CartForge.app itself; ditto keeps the framework's symlinks.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "==> Done: $ZIP"
