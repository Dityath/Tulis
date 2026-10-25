#!/usr/bin/env bash
# Export macOS icon and web PNG sizes from the generated master; requires macOS tools.
set -euo pipefail
cd "$(dirname "$0")/.."
ICONSET="build/Tulis.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Support/Icons/tulis-source.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  retina=$((size * 2))
  sips -z "$retina" "$retina" Support/Icons/tulis-source.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o Support/Tulis.icns
for size in 16 32 48 180 192 512; do
  sips -z "$size" "$size" Support/Icons/tulis-source.png --out "Support/Icons/tulis-${size}.png" >/dev/null
done
