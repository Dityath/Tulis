#!/usr/bin/env bash
# Builds Tulis and wraps the executable into build/Tulis.app.
# Usage: scripts/bundle.sh [debug|release] [swift build options...]
# Defaults to release and forwards build options such as --scratch-path.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
if [[ "${1:-}" == "debug" || "${1:-}" == "release" ]]; then
  CONFIG="$1"
  shift
fi
BUILD_ARGS=("$@")
swift build -c "$CONFIG" ${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" ${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"} --show-bin-path)"

APP="build/Tulis.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Tulis" "$APP/Contents/MacOS/Tulis"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/Tulis.icns "$APP/Contents/Resources/Tulis.icns"
# Command-line launcher; scripts/install.sh links it into PATH.
cp scripts/tulis "$APP/Contents/Resources/tulis"
chmod +x "$APP/Contents/Resources/tulis"
# macOS 26 shows icons that are not in its asset format inside a gray plate. Compile
# the Icon Composer icon when Xcode's actool is available; Info.plist names it via
# CFBundleIconName and keeps Tulis.icns as the fallback.
if xcrun --find actool >/dev/null 2>&1; then
  ICON_OUT="build/AppIcon"
  rm -rf "$ICON_OUT" && mkdir -p "$ICON_OUT"
  xcrun actool Support/AppIcon.icon --compile "$ICON_OUT" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$ICON_OUT/partial.plist" >/dev/null
  cp "$ICON_OUT/Assets.car" "$APP/Contents/Resources/Assets.car"
else
  echo "warning: actool not found (needs Xcode); macOS 26 will show the icon on a plate" >&2
fi

codesign --force --sign - "$APP"
echo "Built $APP"
