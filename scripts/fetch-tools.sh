#!/bin/bash
# Fetches and builds the command-line tools into Vendor/tools:
#   makerom      3DSGuy/Project_CTR (MIT), prebuilt macOS release, made universal with lipo
#   bannertool   carstene1ns/3ds-bannertool (MIT), built from source as a universal binary
#   nds/         YANBF (MIT; bootstrap GPL-2): forwarder.elf, build-cia.rsf, dsboot.wav, bootstrap.cia
set -euo pipefail

MAKEROM_VERSION="v0.19.0"
BANNERTOOL_VERSION="1.2.3"
YANBF_VERSION="v1.6.3"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/tools"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT/nds"

fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }

echo "==> makerom $MAKEROM_VERSION"
CTR="https://github.com/3DSGuy/Project_CTR/releases/download/makerom-$MAKEROM_VERSION"
for arch in arm64 x86_64; do
  fetch "$CTR/makerom-$MAKEROM_VERSION-macos_$arch.zip" "$WORK/makerom-$arch.zip"
  mkdir -p "$WORK/makerom-$arch"
  unzip -oq "$WORK/makerom-$arch.zip" -d "$WORK/makerom-$arch"
done
lipo -create "$WORK/makerom-arm64/makerom" "$WORK/makerom-x86_64/makerom" -output "$OUT/makerom"
chmod +x "$OUT/makerom"

echo "==> bannertool $BANNERTOOL_VERSION (build from source)"
fetch "https://github.com/carstene1ns/3ds-bannertool/releases/download/$BANNERTOOL_VERSION/bannertool-$BANNERTOOL_VERSION.tar.gz" \
  "$WORK/bannertool.tar.gz"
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
fetch "$YANBF/YANBF-macOS.zip" "$WORK/yanbf-outer.zip"
# The release asset is a zip that holds the real YANBF-macOS.zip.
unzip -oq "$WORK/yanbf-outer.zip" -d "$WORK/yanbf"
unzip -oqj "$WORK/yanbf/YANBF-macOS.zip" 'generator/data/forwarder.elf' 'generator/data/build-cia.rsf' \
  'generator/data/dsboot.wav' 'bootstrap.cia' -d "$OUT/nds"
fetch "https://raw.githubusercontent.com/YANBForwarder/YANBF/2e56f2cc25350b0ad533099c8c1135d8a8c4231a/generator/data/template.bcmdl" \
  "$OUT/nds/template.bcmdl"
fetch "https://raw.githubusercontent.com/YANBForwarder/YANBF/$YANBF_VERSION/license.txt" "$OUT/nds/YANBF-LICENSE.txt" \
  || echo "   (YANBF license not fetched; see https://github.com/YANBForwarder/YANBF)"

echo "==> done: $OUT"
ls -la "$OUT" "$OUT/nds"
