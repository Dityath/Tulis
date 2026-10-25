#!/usr/bin/env bash
# Builds Tulis, installs it into /Applications, and links the `tulis` command.
# Usage: scripts/install.sh [bin-dir]   (default bin dir: ~/.local/bin)
# Quit Tulis first; a running copy keeps using the old build until it is relaunched.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN_DIR="${1:-$HOME/.local/bin}"
APP="/Applications/Tulis.app"

scripts/bundle.sh
ditto build/Tulis.app "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

mkdir -p "$BIN_DIR"
ln -sf "$APP/Contents/Resources/tulis" "$BIN_DIR/tulis"
echo "Installed $APP and $BIN_DIR/tulis"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: $BIN_DIR is not in PATH; add it to use the tulis command" >&2 ;;
esac
