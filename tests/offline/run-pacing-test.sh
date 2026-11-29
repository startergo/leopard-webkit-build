#!/bin/bash
# Build+run the pacing clock/cap logic test. Prefers the worker's
# Source/WebCore/platform/graphics/ffmpeg/pacing_logic.h (the fix) when present;
# otherwise builds against the in-file reference (buggy) model, which FAILS the
# deadlock case (proving the test detects the bug).
#   tests/offline/run-pacing-test.sh [SOURCE_DIR]   (default: ../../sources_610)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
SRC="${1:-$ROOT/sources_610}"; SRC="$(cd "$SRC" 2>/dev/null && pwd)" || { echo "no SOURCE_DIR"; exit 2; }
FFM="$SRC/Source/WebCore/platform/graphics/ffmpeg"
OUT="$HERE/_out"; mkdir -p "$OUT"
INC=""
[ -f "$FFM/pacing_logic.h" ] && INC="-I$FFM" && echo "using worker pacing_logic.h"
clang++ -std=c++17 -O2 $INC "$HERE/pacing_logic_test.cpp" -o "$OUT/pacing_test" 2> "$OUT/pacing_build.err" || {
  echo "build failed:"; sed 's/^/  /' "$OUT/pacing_build.err" | head -20; exit 1; }
"$OUT/pacing_test"
