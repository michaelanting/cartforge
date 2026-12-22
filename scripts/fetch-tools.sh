#!/bin/bash
# Fetches and builds the command-line tools into Vendor/tools:
#   makerom      3DSGuy/Project_CTR (MIT), prebuilt macOS release, made universal with lipo
#   bannertool   carstene1ns/3ds-bannertool (MIT), built from source as a universal binary
#   nds/         YANBF forwarder (MIT): forwarder.elf, build-cia.rsf, dsboot.wav
#                (bootstrap.cia, GPL-2, is downloaded by the app when needed, not bundled)
set -euo pipefail

MAKEROM_VERSION="v0.19.0"
BANNERTOOL_VERSION="1.2.3"
YANBF_VERSION="v1.6.3"

# SHA-256 of every download. A release asset can be replaced after its tag is set, and these
# files end up in the app (makerom, bannertool) or on the 3DS (forwarder.elf). When you change a
# version above, download the new files, check them, and update these sums.
MAKEROM_ARM64_SHA256="ea222647bf362d1aa0d8b7570dc65e7968ce6b3d7b103e9cc815a99698d930e0"
MAKEROM_X86_64_SHA256="a52563e5549cd2dd84e9b8d1cb0d1fdf15ea9bd0f6241e2e178fe4e4bf3a9277"
BANNERTOOL_SHA256="3ae61ff21c7762e75ba37a57f248cc0d6a9d4bff92207c57f7420a86dfbd08e6"
YANBF_SHA256="556415027aa64494c879391f868d2ef2546f0a5f8f3ca6e1332aa58cf4c76f43"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/tools"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT/nds"

# fetch URL FILE SHA256: downloads and stops the script when the file is not the expected one.
fetch() {
  curl -fsSL --retry 3 -o "$2" "$1"
  echo "$3  $2" | shasum -a 256 -c --quiet - || { echo "Checksum mismatch: $1" >&2; exit 1; }
}

echo "==> makerom $MAKEROM_VERSION"
CTR="https://github.com/3DSGuy/Project_CTR/releases/download/makerom-$MAKEROM_VERSION"
for arch in arm64 x86_64; do
  sum="$MAKEROM_ARM64_SHA256"; [ "$arch" = x86_64 ] && sum="$MAKEROM_X86_64_SHA256"
  fetch "$CTR/makerom-$MAKEROM_VERSION-macos_$arch.zip" "$WORK/makerom-$arch.zip" "$sum"
  mkdir -p "$WORK/makerom-$arch"
  unzip -oq "$WORK/makerom-$arch.zip" -d "$WORK/makerom-$arch"
done
lipo -create "$WORK/makerom-arm64/makerom" "$WORK/makerom-x86_64/makerom" -output "$OUT/makerom"
chmod +x "$OUT/makerom"

echo "==> bannertool $BANNERTOOL_VERSION (build from source)"
fetch "https://github.com/carstene1ns/3ds-bannertool/releases/download/$BANNERTOOL_VERSION/bannertool-$BANNERTOOL_VERSION.tar.gz" \
  "$WORK/bannertool.tar.gz" "$BANNERTOOL_SHA256"
tar xzf "$WORK/bannertool.tar.gz" -C "$WORK"
BT="$WORK/bannertool-$BANNERTOOL_VERSION/source"
# clang rejects the GCC-only initialized variable-length array in lz11.cpp; padLength is 1-3.
sed -i '' 's/u8 pad\[padLength\] = {0};/u8 pad[4] = {0};/' "$BT/3ds/lz11.cpp"
clang++ -std=c++17 -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -w \
  -DVERSION="\"$BANNERTOOL_VERSION\"" \
  -DSTBI_ONLY_PNG -DSTBI_NO_LINEAR -DSTBI_NO_STDIO -DSTB_VORBIS_NO_PUSHDATA_API -DSTB_VORBIS_NO_STDIO \
  -DDR_WAV_NO_STDIO -I"$BT" -I"$BT/pc" \
  "$BT"/main.cpp "$BT"/log.cpp "$BT"/types.cpp "$BT"/utils.cpp \
  "$BT"/3ds/cbmd.cpp "$BT"/3ds/cwav.cpp "$BT"/3ds/lz11.cpp \
  "$BT"/pc/stb_image.cpp "$BT"/pc/stb_vorbis.cpp "$BT"/pc/dr_wav.cpp \
  -o "$OUT/bannertool"
cp "$WORK/bannertool-$BANNERTOOL_VERSION/LICENSE.txt" "$OUT/bannertool-LICENSE.txt"

echo "==> YANBF $YANBF_VERSION forwarder files"
YANBF="https://github.com/YANBForwarder/YANBF/releases/download/$YANBF_VERSION"
fetch "$YANBF/YANBF-macOS.zip" "$WORK/yanbf-outer.zip" "$YANBF_SHA256"
# The release asset is a zip that holds the real YANBF-macOS.zip.
unzip -oq "$WORK/yanbf-outer.zip" -d "$WORK/yanbf"
unzip -oqj "$WORK/yanbf/YANBF-macOS.zip" 'generator/data/forwarder.elf' 'generator/data/build-cia.rsf' \
  'generator/data/dsboot.wav' -d "$OUT/nds"

echo "==> done: $OUT"
ls -la "$OUT" "$OUT/nds"
