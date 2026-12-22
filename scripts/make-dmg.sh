#!/bin/bash
# Packs dist/CartForge.app into dist/CartForge-<version>.dmg. Run scripts/bundle-app.sh first.
#
# Optional environment:
#   VERSION                   version in the DMG name (default: CFBundleShortVersionString of the app)
#   DEVELOPER_ID_APPLICATION  signing identity, e.g. "Developer ID Application: Name (TEAMID)";
#                             re-signs the tools and the app with the hardened runtime, and signs the DMG
#   NOTARY_KEYCHAIN_PROFILE   notarytool keychain profile (xcrun notarytool store-credentials), or
#   NOTARY_KEY_ID, NOTARY_ISSUER_ID, NOTARY_KEY_PATH
#                             App Store Connect API key (.p8) for notarytool
# Without DEVELOPER_ID_APPLICATION the app keeps its ad-hoc signature and nothing is notarized.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/CartForge.app"
VOLNAME="CartForge"

[ -d "$APP" ] || { echo "Not found: $APP (run scripts/bundle-app.sh first)" >&2; exit 1; }

if [ -z "${VERSION:-}" ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
fi
DMG="$ROOT/dist/CartForge-$VERSION.dmg"
echo "==> CartForge $VERSION"

SIGN_ID="${DEVELOPER_ID_APPLICATION:-}"

if [ -n "$SIGN_ID" ]; then
  echo "==> Signing with \"$SIGN_ID\" (hardened runtime)"
  # Inner binaries first, then the bundle; no --deep.
  for tool in makerom bannertool; do
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Resources/tools/$tool"
  done
  # Sparkle's helpers and the framework need the same Team ID as the app, or library validation
  # stops the app from loading Sparkle.
  SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
  if [ -d "$SPARKLE_FW" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SPARKLE_FW/Versions/B/Autoupdate"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SPARKLE_FW/Versions/B/Updater.app"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SPARKLE_FW"
  fi
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  echo "==> DEVELOPER_ID_APPLICATION not set: keeping the ad-hoc signature"
fi

echo "==> Building $(basename "$DMG")"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/CartForge.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null

if [ -n "$SIGN_ID" ]; then
  echo "==> Signing the DMG"
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
fi

NOTARY_ARGS=()
if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
elif [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ] && [ -n "${NOTARY_KEY_PATH:-}" ]; then
  NOTARY_ARGS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
fi

if [ ${#NOTARY_ARGS[@]} -eq 0 ]; then
  echo "==> Notarization skipped: set NOTARY_KEYCHAIN_PROFILE or NOTARY_KEY_ID/NOTARY_ISSUER_ID/NOTARY_KEY_PATH"
elif [ -z "$SIGN_ID" ]; then
  echo "==> Notarization skipped: it needs a Developer ID signature (DEVELOPER_ID_APPLICATION)"
else
  echo "==> Notarizing (this can take a few minutes)"
  xcrun notarytool submit "$DMG" "${NOTARY_ARGS[@]}" --wait
  echo "==> Stapling the ticket"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi

echo "==> Done: $DMG"
