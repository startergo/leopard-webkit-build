#!/bin/bash
# Offline gate for JavaScriptCore language-feature backports (leopard-webkit-build).
# Builds host jsc shells from SOURCE_DIR (incremental; one build dir per source tree and arch)
# and runs tests/offline/jsc/[0-9]*.js (each prints "PASS <name>" or FAIL lines) in two modes:
#   arm64-interp : native Apple Silicon, LLInt + Yarr interpreter (JITs off: 2020 JSC JIT
#                  memory setup bus-errors on current arm64 macOS)
#   x86_64-jit   : x86_64 under Rosetta with all JIT tiers ON (the browser's arch + tiers);
#                  the tests' hot loops force tier-up into baseline/DFG/FTL and the RegExp JIT.
# A test passes only if it passes in every mode that ran.
#   tests/offline/run-jsc-tests.sh [SOURCE_DIR] [--only PATTERN] [--no-build] [--mode arm64-interp|x86_64-jit]
#                                  [--upstream SUITE]
# --upstream SUITE runs tests/offline/jsc-upstream/SUITE/*.js instead: upstream WebKit JSTests/stress files
# (plain jsc scripts; pass = exit 0 within 120 s). Only files that pass on the macOS system jsc are kept there.
# Exit: 0 all pass, 1 failures, 2 build failure.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
SRC="$ROOT/sources_610"; ONLY=""; BUILD=1; MODES="arm64-interp x86_64-jit"; SUITE=""
while [ $# -gt 0 ]; do case "$1" in
  --only) ONLY="$2"; shift 2;; --no-build) BUILD=0; shift;; --mode) MODES="$2"; shift 2;; --upstream) SUITE="$2"; shift 2;;
  *) SRC="$1"; shift;; esac; done
SRC="$(cd "$SRC" && pwd)"
NAME="$(basename "$SRC")"; [ "$SRC" = "$ROOT/sources_610" ] && NAME=main
status=0
for MODE in $MODES; do
  case "$MODE" in
    arm64-interp) ARCH=""; OUT="$ROOT/build-jsc-host/out-$NAME"; ENVV="JSC_useJIT=false JSC_useRegExpJIT=false";;
    x86_64-jit)   ARCH=x86_64; OUT="$ROOT/build-jsc-host/out-$NAME-x86_64"; ENVV="JSC_useConcurrentJIT=false";;
    *) echo "unknown mode $MODE"; exit 2;;
  esac
  echo "=== mode $MODE  ($OUT)"
  if [ $BUILD = 1 ]; then
    if [ ! -e "$OUT" ] && command -v ccache >/dev/null 2>&1; then   # shared-ccache layout, see build-jsc-host/build.sh
      REAL="$SRC/.jsc-build/${ARCH:-arm64}"; mkdir -p "$REAL"; ln -s "$REAL" "$OUT"
    fi
    mkdir -p "$OUT"
    if ! JSC_HOST_ARCH="$ARCH" "$ROOT/build-jsc-host/build.sh" "$SRC" "$OUT" > "$OUT/build.log" 2>&1; then
      echo "BUILD FAILED ($MODE). First errors:"; grep -E "error:" "$OUT/build.log" | sed "s|$SRC/||" | head -15; exit 2
    fi
  fi
  JSC="$OUT/bin/jsc"; [ -x "$JSC" ] || { echo "no jsc at $JSC (build first)"; exit 2; }
  fails=0; ran=0
  if [ -n "$SUITE" ]; then
    for t in "$HERE"/jsc-upstream/"$SUITE"/*.js; do
      b="$(basename "$t" .js)"; [ -n "$ONLY" ] && [[ "$b" != *$ONLY* ]] && continue
      ran=$((ran+1))
      out="$(cd "$(dirname "$t")" && env $ENVV DYLD_FRAMEWORK_PATH="$OUT/lib" perl -e 'alarm 120; exec @ARGV' "$JSC" "$t" 2>&1)"; rc=$?
      if [ $rc = 0 ]; then echo "PASS $b"
      else fails=$((fails+1)); echo "$out" | head -4 | sed 's/^/  /'; [ $rc -gt 128 ] && echo "  (killed/crashed: signal $((rc-128)))"; echo "FAIL $b"; fi
    done
    echo "== $MODE upstream/$SUITE: $((ran-fails))/$ran passed"; [ $fails = 0 ] || status=1
    continue
  fi
  for t in "$HERE"/jsc/[0-9]*.js; do
    b="$(basename "$t" .js)"; [ -n "$ONLY" ] && [[ "$b" != *$ONLY* ]] && continue
    ran=$((ran+1))
    out="$(env $ENVV DYLD_FRAMEWORK_PATH="$OUT/lib" "$JSC" "$HERE/jsc/_harness.js" "$t" 2>&1)"; rc=$?
    if echo "$out" | grep -q "^PASS $b$"; then echo "PASS $b"
    else fails=$((fails+1)); echo "$out" | grep -E "FAIL|Error|error|Exception" | head -6 | sed 's/^/  /'
         [ $rc -gt 128 ] && echo "  (crashed: signal $((rc-128)))"; echo "FAIL $b"; fi
  done
  echo "== $MODE: $((ran-fails))/$ran passed"; [ $fails = 0 ] || status=1
done
exit $status
