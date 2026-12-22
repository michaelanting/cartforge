#!/bin/bash
# End-to-end test of in-app updates with CartForge itself, on this Mac, without GitHub.
#
# Builds two versions (0.0.1 and 0.0.2) of a separate test app: its own bundle ID
# (nl.mlanting.cartforge.updatetest, so its own preferences and caches), its own data folder
# ("CartForge Update Test" in Application Support, so your projects are never touched), a
# throwaway EdDSA key and a feed on http://127.0.0.1. Then it starts 0.0.1 and waits until 0.0.2
# runs from the same place, and checks the result. Everything is removed afterwards, and
# dist/CartForge.app is rebuilt as a normal build.
#
# This opens CartForge windows and needs you to click: run it when you can.
#
#   scripts/test-update.sh                  update 0.0.1 → 0.0.2 (click "Install Update")
#   scripts/test-update.sh --bad-signature  the update is signed with another key: Sparkle must
#                                           refuse it, and CartForge offers the GitHub page
#   scripts/test-update.sh --prepare-only   build and sign everything, launch nothing
#
# Needs OpenSSL 3 (Homebrew: brew install openssl@3) for the throwaway key.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-update}"
case "$MODE" in update|--bad-signature|--prepare-only) ;; *) sed -n '2,19p' "$0" >&2; exit 2 ;; esac

BUNDLE_ID="nl.mlanting.cartforge.updatetest"
SUPPORT_FOLDER="CartForge Update Test"
PORT="${PORT:-8766}"
FEED="http://127.0.0.1:$PORT/appcast.xml"

OPENSSL=""
for candidate in openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
  if command -v "$candidate" >/dev/null && "$candidate" version 2>/dev/null | grep -q '^OpenSSL [3-9]'; then
    OPENSSL="$(command -v "$candidate")"; break
  fi
done
[ -n "$OPENSSL" ] || { echo "OpenSSL 3 not found (macOS's own openssl has no Ed25519): brew install openssl@3" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cartforge-update-test.XXXXXX")"
APP="$WORK/apps/CartForge.app"
SERVER_PID=""

cleanup() {
  set +e
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  pkill -f "$APP/Contents/MacOS/CartForge" 2>/dev/null
  rm -rf "$WORK" "$HOME/Library/Caches/$BUNDLE_ID" "$HOME/Library/HTTPStorages/$BUNDLE_ID" \
    "$HOME/Library/Application Support/$SUPPORT_FOLDER" "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1
  echo "==> Rebuilding dist/CartForge.app as a normal build"
  "$ROOT/scripts/bundle-app.sh" >/dev/null 2>&1 || echo "Rebuild failed: run scripts/bundle-app.sh" >&2
}
trap cleanup EXIT

# A test build: other bundle ID and data folder, the throwaway key, the local feed.
build() {
  VERSION="$1" CARTFORGE_BUNDLE_ID="$BUNDLE_ID" CARTFORGE_SUPPORT_FOLDER="$SUPPORT_FOLDER" \
    SPARKLE_PUBLIC_KEY="$PUBLIC_KEY" SPARKLE_FEED_URL="$FEED" "$ROOT/scripts/bundle-app.sh" 2>&1 >/dev/null \
    | { grep -v "replacing existing signature" >&2 || true; }
}

echo "==> Throwaway keys in $WORK"
mkdir -p "$WORK/keys" "$WORK/feed" "$WORK/apps"
"$OPENSSL" genpkey -algorithm ed25519 -out "$WORK/keys/key.pem"
"$OPENSSL" pkey -in "$WORK/keys/key.pem" -outform DER | tail -c 32 | base64 > "$WORK/keys/seed.txt"
PUBLIC_KEY="$("$OPENSSL" pkey -in "$WORK/keys/key.pem" -pubout -outform DER | tail -c 32 | base64)"
"$OPENSSL" genpkey -algorithm ed25519 -out "$WORK/keys/other.pem"
"$OPENSSL" pkey -in "$WORK/keys/other.pem" -outform DER | tail -c 32 | base64 > "$WORK/keys/other.txt"

echo "==> Building 0.0.2 (the update)"
build 0.0.2
VERSION=0.0.2 "$ROOT/scripts/make-update-zip.sh" >/dev/null
mv "$ROOT/dist/CartForge-0.0.2.zip" "$WORK/feed/"

echo "==> Building 0.0.1 (installed)"
build 0.0.1
ditto "$ROOT/dist/CartForge.app" "$APP"

SIGN_UPDATE="$(find "$ROOT"/.build*/artifacts -path '*/Sparkle/bin/sign_update' -type f 2>/dev/null | head -1)"
[ -x "$SIGN_UPDATE" ] || { echo "sign_update not found under .build*/artifacts" >&2; exit 1; }
SIGNING_KEY="$WORK/keys/seed.txt"
[ "$MODE" = "--bad-signature" ] && SIGNING_KEY="$WORK/keys/other.txt"

echo "==> Signing and writing the feed"
attributes="$("$SIGN_UPDATE" --ed-key-file - "$WORK/feed/CartForge-0.0.2.zip" < "$SIGNING_KEY")"
cat > "$WORK/feed/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>CartForge</title>
    <item>
      <title>CartForge 0.0.2</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>0.0.2</sparkle:version>
      <sparkle:shortVersionString>0.0.2</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>27.0</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[
### Test
- A local update test (scripts/test-update.sh).
]]></description>
      <enclosure url="http://127.0.0.1:$PORT/CartForge-0.0.2.zip" type="application/octet-stream" $attributes/>
    </item>
  </channel>
</rss>
XML
# The feed is always signed with the right key: with --bad-signature only the archive is wrong.
"$SIGN_UPDATE" --ed-key-file - "$WORK/feed/appcast.xml" < "$WORK/keys/seed.txt" >/dev/null

if [ "$MODE" = "--prepare-only" ]; then
  "$SIGN_UPDATE" --verify --ed-key-file - "$WORK/feed/appcast.xml" < "$WORK/keys/seed.txt"
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" -c "Print :CFBundleVersion" -c "Print :SUFeedURL" \
    -c "Print :CartForgeSupportFolder" "$APP/Contents/Info.plist"
  codesign --verify --strict --deep "$APP"
  echo "==> Prepared and checked; nothing launched"
  exit 0
fi

python3 -I -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/feed" >/dev/null 2>&1 &
SERVER_PID=$!
sleep 1
curl -fsS -o /dev/null "$FEED" || { echo "The local feed server did not start on port $PORT" >&2; exit 1; }

echo "==> Starting CartForge 0.0.1 from $APP"
# -SUEnableAutomaticChecks NO: only the check you start (passed on the command line, not saved).
open -n "$APP" --args -SUEnableAutomaticChecks NO
if [ "$MODE" = "--bad-signature" ]; then
  echo "In CartForge 0.0.1: CartForge → Check for Updates… → Install Update."
  echo "Expected: Sparkle says the update is improperly signed, then CartForge offers the GitHub page."
  read -r -p "Press Return when you have seen it. "
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
  [ "$version" = "0.0.1" ] && echo "OK: 0.0.1 is still installed" || { echo "FAIL: version is now $version" >&2; exit 1; }
  exit 0
fi

echo "In CartForge 0.0.1: CartForge → Check for Updates… → Install Update (then Install and Relaunch)."
echo "Waiting up to 5 minutes for 0.0.2…"
for _ in $(seq 1 300); do
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$version" = "0.0.2" ] && pgrep -f "$APP/Contents/MacOS/CartForge" >/dev/null; then break; fi
  sleep 1
done

failed=0
check() { if eval "$2"; then echo "OK: $1"; else echo "FAIL: $1" >&2; failed=1; fi; }
check "0.0.2 is installed in the same place" '[ "$version" = "0.0.2" ]'
check "0.0.2 is running" 'pgrep -f "$APP/Contents/MacOS/CartForge" >/dev/null'
check "no quarantine on the update" '! xattr -r "$APP" 2>/dev/null | grep -q com.apple.quarantine'
check "the signature is valid" 'codesign --verify --strict --deep "$APP" 2>/dev/null'
check "the test app used its own data folder" '[ -d "$HOME/Library/Application Support/$SUPPORT_FOLDER" ]'
echo "Also check by eye: no Gatekeeper window, and no question about the local network."
read -r -p "Press Return to stop the test app and clean up. "
exit "$failed"
