#!/usr/bin/env bash
# Builds Tulis, installs it into /Applications, and links the `tulis` command.
# Usage: scripts/install.sh [bin-dir]   (default bin dir: ~/.local/bin)
# Quit Tulis first; a running copy keeps using the old build until it is relaunched.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN_DIR="${1:-$HOME/.local/bin}"
# The overrides let Tests/ScriptTests install into a temporary folder.
APP="${TULIS_INSTALL_APP:-/Applications/Tulis.app}"
LSREGISTER="${TULIS_LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"

scripts/bundle.sh

APP_DIR="$(dirname "$APP")"
APP_NAME="$(basename "$APP")"
mkdir -p "$APP_DIR"
STAGE="$(mktemp -d "$APP_DIR/.tulis-install.XXXXXX")"
NEW_APP="$STAGE/$APP_NAME"
OLD_APP="$STAGE/old-$APP_NAME"
if ! ditto build/Tulis.app "$NEW_APP"; then
  rm -rf "$STAGE"
  exit 1
fi

had_old=false
if [[ -e "$APP" || -L "$APP" ]]; then
  if ! mv "$APP" "$OLD_APP"; then
    rm -rf "$STAGE"
    exit 1
  fi
  had_old=true
fi

if ! mv "$NEW_APP" "$APP"; then
  if [[ "$had_old" == true ]]; then
    if ! mv "$OLD_APP" "$APP"; then
      echo "install: could not restore $APP; it is at $OLD_APP" >&2
      exit 1
    fi
  fi
  rm -rf "$STAGE"
  exit 1
fi
rm -rf "$STAGE"

"$LSREGISTER" -f "$APP"

mkdir -p "$BIN_DIR"
ln -sf "$APP/Contents/Resources/tulis" "$BIN_DIR/tulis"
echo "Installed $APP and $BIN_DIR/tulis"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: $BIN_DIR is not in PATH; add it to use the tulis command" >&2 ;;
esac
