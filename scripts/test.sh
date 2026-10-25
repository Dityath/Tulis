#!/usr/bin/env bash
# Runs the test suite. With only Command Line Tools installed (no Xcode),
# Swift Testing lives outside the default search paths, so point at it.
# Fails loudly if a test process exits without printing its summary line.
set -uo pipefail
cd "$(dirname "$0")/.."

log=$(mktemp) || { echo "error: mktemp failed" >&2; exit 1; }
trap 'rm -f "$log"' EXIT

CLT_DEV=/Library/Developer/CommandLineTools/Library/Developer
if xcode-select -p | grep -q CommandLineTools; then
  F="$CLT_DEV/Frameworks"
  swift test \
    -Xswiftc -F"$F" -Xlinker -F"$F" \
    -Xlinker -rpath -Xlinker "$F" \
    -Xlinker -rpath -Xlinker "$CLT_DEV/usr/lib" "$@" 2>&1 | tee "$log"
else
  swift test "$@" 2>&1 | tee "$log"
fi
status=${PIPESTATUS[0]}

started=$(grep -c "Test run started" "$log" || true)
finished=$(grep -c "Test run with" "$log" || true)
if [ "$status" -eq 0 ]; then
  # Listing/help invocations never start a test run.
  case " $* " in *" --list-tests "*|*" list "*|*" --help "*|*" -h "*) exit 0 ;; esac
  if [ "$started" -lt 1 ] || [ "$finished" -ne "$started" ]; then
    echo "error: $started Swift Testing run(s) started, $finished printed a summary; a test process exited early or never ran." >&2
    exit 1
  fi
elif [ "$finished" -lt "$started" ]; then
  echo "error: $started Swift Testing run(s) started but only $finished printed a summary; a test process exited early." >&2
fi
exit "$status"
