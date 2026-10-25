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

codesign --force --sign - "$APP"
echo "Built $APP"
