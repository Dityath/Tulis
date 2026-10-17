#!/usr/bin/env bash
# Runs the test suite. With only Command Line Tools installed (no Xcode),
# Swift Testing lives outside the default search paths, so point at it.
set -euo pipefail
cd "$(dirname "$0")/.."

CLT_DEV=/Library/Developer/CommandLineTools/Library/Developer
if xcode-select -p | grep -q CommandLineTools; then
  F="$CLT_DEV/Frameworks"
  swift test \
    -Xswiftc -F"$F" -Xlinker -F"$F" \
    -Xlinker -rpath -Xlinker "$F" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/usr/lib" "$@"
else
  swift test "$@"
fi
