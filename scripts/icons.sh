#!/usr/bin/env bash
# Regenerates the icon assets from the generated master; requires macOS tools.
# Support/AppIcon.icon (Icon Composer format) is the macOS 26 app icon. Its T layer is
# extracted from the master, and actool renders the matching Support/Tulis.icns used
# by older macOS versions. Without Xcode's actool the ICNS falls back to the master.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O scripts/icon-glyph.swift -o build/icon-glyph
build/icon-glyph Support/Icons/tulis-source.png Support/AppIcon.icon/Assets/T.png

if xcrun --find actool >/dev/null 2>&1; then
  OUT="build/AppIcon"
  rm -rf "$OUT" && mkdir -p "$OUT"
  xcrun actool Support/AppIcon.icon --compile "$OUT" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$OUT/partial.plist" >/dev/null
  cp "$OUT/AppIcon.icns" Support/Tulis.icns
else
  ICONSET="build/Tulis.iconset"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Support/Icons/tulis-source.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" Support/Icons/tulis-source.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Support/Tulis.icns
fi

for size in 16 32 48 180 192 512; do
  sips -z "$size" "$size" Support/Icons/tulis-source.png --out "Support/Icons/tulis-${size}.png" >/dev/null
done
