#!/usr/bin/env bash
# Runs only the large-document performance suite. Swift Testing executes suites in
# parallel, so measuring this suite alongside the rest of the suite would record
# CPU contention instead of editor cost.
set -euo pipefail
cd "$(dirname "$0")/.."

exec scripts/test.sh --filter "LargeDocumentPerformanceTests"
