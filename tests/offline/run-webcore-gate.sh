#!/bin/bash
# Offline WebCore gate: build a sources_610 worktree into its own browser build dir, deploy the
# frameworks to the 10.6 test machine and run self-checking pages there with tools/webprobe
# (an offscreen WebView driven over SSH; no GUI interaction, no installation).
#   tests/offline/run-webcore-gate.sh <worktree> [--no-build] [--only PATTERN] [--host slmacpro] [--suite css|js|all]
# Suites: tests/offline/webcore/css/[0-9]*.html (each sets window.RESULT = "PASS name" | "FAIL ...")
#         tests/offline/webcore/github/index.html (GitHub CSS snapshot: per-sheet style-rule counts must
#         reach 90% of oracle-counts.json, which was recorded with modern WebKit).
#   --suite js: tests/offline/webcore/js/[0-9]*.html served over HTTP from the test machine
#         (python SimpleHTTPServer on 127.0.0.1:8642, needed for module scripts / import maps).
#   Default suite: css (css pages + github snapshot). --suite all runs both.
# Exit: 0 all pass, 1 failures, 2 build/deploy failure.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
SRC=""; BUILD=1; ONLY=""; HOST="${WK_TEST_HOST:-slmacpro}"; SUITE=css; PORT=8642
while [ $# -gt 0 ]; do case "$1" in --no-build) BUILD=0; shift;; --only) ONLY="$2"; shift 2;; --host) HOST="$2"; shift 2;; --suite) SUITE="$2"; shift 2;; *) SRC="$1"; shift;; esac; done
[ -n "$SRC" ] || { echo "usage: $0 <worktree> [--no-build] [--only PAT]"; exit 2; }
SRC="$(cd "$SRC" && pwd)"; NAME="$(basename "$SRC")"; [ "$SRC" = "$ROOT/sources_610" ] && NAME=main
OUT="$ROOT/build-610-$NAME"; [ $NAME = main ] && OUT="$ROOT/build-610"
FW="$OUT/WebKit.app/Contents/Frameworks/10.6"; REMOTE="/tmp/wkgate"; RFW="$REMOTE/fw-$NAME"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:/opt/local/bin:$PATH"
if [ $BUILD = 1 ]; then
  mkdir -p "$OUT"; LOCK="$OUT/.gate.lock"
  if ! mkdir "$LOCK" 2>/dev/null; then
    other="$(cat "$LOCK/pid" 2>/dev/null)"
    if [ -n "$other" ] && kill -0 "$other" 2>/dev/null; then echo "error: another build of $OUT is already running (pid $other) - wait for it"; exit 2; fi
    rm -rf "$LOCK"; mkdir "$LOCK"
  fi
  echo $$ > "$LOCK/pid"; trap 'rm -rf "$LOCK"' EXIT
  echo "=== building $NAME -> $OUT (log: $OUT/gate-build.log)"
  if ! WK_BROWSER_SOURCE_DIR="$SRC" WK_BROWSER_BUILD_DIR="$OUT" nice -n 10 "$ROOT/build_610.sh" --no-dmg > "$OUT/gate-build.log" 2>&1; then
    echo "BUILD FAILED. First errors:"; grep -E ' error: |FAILED:|\[ERROR\]' "$OUT/gate-build.log" | grep -v NSError | sed "s|$SRC/||" | head -15; exit 2
  fi
fi
[ -d "$FW" ] || { echo "no frameworks at $FW (build first)"; exit 2; }
# The frameworks link with -undefined dynamic_lookup, so a C++ function that is declared but never defined (or only
# defined inline in a header the .cpp didn't include) links fine and kills the page at first call ("Symbol not found",
# SIGTRAP). Catch that here: every undefined C++ symbol must be exported by one of our frameworks / libc++.
UNRES="$(python3 - "$FW" <<'PY'
import subprocess, sys, os, glob
fw = sys.argv[1]
def syms(args, path):
    try: return subprocess.run(["nm"] + args + [path], capture_output=True, text=True).stdout.split()
    except Exception: return []
bins = [os.path.join(fw, n + ".framework", n) for n in ("JavaScriptCore", "WebCore", "WebKitLegacy", "WebKit")]
bins = [b for b in bins if os.path.exists(b)] + glob.glob(os.path.join(fw, "*.dylib"))
defined = set()
for b in bins: defined.update(s for s in syms(["-gU", "-j"], b))
bad = set()
for b in bins:
    for s in syms(["-u", "-j"], b):
        if s.startswith("__ZN") and ("3JSC" in s[:12] or "7WebCore" in s[:14] or "3WTF" in s[:12]) and s not in defined:
            bad.add((os.path.basename(b), s))
for b, s in sorted(bad):
    d = subprocess.run(["c++filt", s[1:]], capture_output=True, text=True).stdout.strip()
    print("%s: %s" % (b, d))
PY
)"
# Known pre-existing unresolved symbols of the shipping build (unused macOS-only UI paths) are listed in
# webcore/unresolved-baseline.txt; anything NEW is reported.
UNRES="$(printf '%s\n' "$UNRES" | grep -vxF -f "$HERE/webcore/unresolved-baseline.txt" | grep . )"
if [ -n "$UNRES" ]; then echo "NEW UNRESOLVED C++ SYMBOLS (declared but never defined/exported - would crash with 'Symbol not found' at first call on 10.6):"; echo "$UNRES" | sed 's/^/  /'; fi
# Safari 5.0.5 (the host app) binds JSC/WebKit symbols lazily: a missing export crashes Safari only when it first
# reaches the call (e.g. WTF::currentTime). Treat any missing one as a build failure.
"$HERE/check-safari-imports.sh" "$FW" || { echo "BUILD BREAKS SAFARI 5.0.5 (see above)"; exit 2; }
echo "=== deploying frameworks to $HOST:$RFW"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" "mkdir -p $RFW $REMOTE/css $REMOTE/github $REMOTE/js" || { echo "cannot reach $HOST"; exit 2; }
rsync -a --delete "$FW/" "$HOST:$RFW/" && rsync -a "$HERE/webcore/css/" "$HOST:$REMOTE/css/" && rsync -a "$HERE/webcore/github/" "$HOST:$REMOTE/github/" \
  && rsync -a --delete "$HERE/webcore/js/" "$HOST:$REMOTE/js/" \
  && rsync -a "$HERE/webcore/webprobe" "$HOST:$REMOTE/webprobe" || { echo "deploy failed"; exit 2; }
# Only one gate may run pages on the test machine at a time (shared HTTP port, CPU-sensitive timeouts).
for i in $(seq 1 120); do ssh -o BatchMode=yes "$HOST" "mkdir $REMOTE/.run.lock 2>/dev/null && echo $$ > $REMOTE/.run.lock/pid" && break
  [ $i = 1 ] && echo "=== waiting for another gate to finish on $HOST (max 20 min, then the lock is treated as stale)"; sleep 10; done
trap 'ssh -o BatchMode=yes "$HOST" "rm -rf $REMOTE/.run.lock" >/dev/null 2>&1; [ -n "${LOCK:-}" ] && rm -rf "$LOCK"' EXIT
RUN="cd $REMOTE && DYLD_FRAMEWORK_PATH=$RFW DYLD_LIBRARY_PATH=$RFW perl -e 'alarm 60; exec @ARGV' ./webprobe"
fails=0; ran=0
if [ "$SUITE" = js ] || [ "$SUITE" = all ]; then
  ssh -o BatchMode=yes "$HOST" "cd $REMOTE && (python $REMOTE/js/rangeserver.py $PORT > /tmp/wkgate-http.log 2>&1 & echo \$! > /tmp/wkgate-http.pid); sleep 1"
  # Built-in ad blocker: allowlist the localhost host used by 91-adblock-allowlist, then warm the compiled-rule cache
  # once (a cold EasyList compile can take minutes on the test machine; the result is cached in ~/Library/Caches).
  ssh -o BatchMode=yes "$HOST" "defaults write webprobe LeopardAdBlockAllowlist -array localhost"
  if { [ -z "$ONLY" ] || [[ adblock == *$ONLY* ]] || [[ 90 == *$ONLY* ]]; } \
     && grep -qa LeopardAdBlock "$FW"/WebKitLegacy.framework/Versions/A/WebKitLegacy 2>/dev/null; then
    # Contract: the ad blocker writes ~/Library/Caches/LeopardAdBlock/*.ready once its compiled lists are cached.
    ssh -o BatchMode=yes "$HOST" "cd $REMOTE && (DYLD_FRAMEWORK_PATH=$RFW DYLD_LIBRARY_PATH=$RFW perl -e 'alarm 900; exec @ARGV' ./webprobe http://127.0.0.1:$PORT/js/ads/benign.js window.LEOPARD_NEVER 890 >/dev/null 2>&1 & echo \$! > /tmp/wkgate-warm.pid);
      t0=\$(date +%s); for i in \$(seq 1 180); do ls ~/Library/Caches/LeopardAdBlock/*.ready >/dev/null 2>&1 && break; sleep 5; done;
      echo \"=== adblock cache warm after \$((\$(date +%s)-t0))s: \$(ls ~/Library/Caches/LeopardAdBlock/ 2>/dev/null | tr '\\n' ' ')\";
      sleep 2; kill \$(cat /tmp/wkgate-warm.pid) 2>/dev/null; rm -f /tmp/wkgate-warm.pid" || true
  fi
  for t in "$HERE"/webcore/js/[0-9]*.html; do
    b="$(basename "$t" .html)"; [ -n "$ONLY" ] && [[ "$b" != *$ONLY* ]] && continue; ran=$((ran+1))
    r="$(ssh -o BatchMode=yes "$HOST" "$RUN http://127.0.0.1:$PORT/js/$b.html window.RESULT 20 2>/dev/null")"
    case "$r" in "PASS "*) echo "PASS $b";; *) echo "FAIL $b: ${r:-<no result / crash>}" | cut -c1-600; fails=$((fails+1));; esac
    if [ -n "${WEBPROBE_STDERR:-}" ]; then # diagnostics only: re-run the page keeping the browser's stderr in local /tmp/webprobe-stderr-$b.log; default behaviour unchanged
      "ssh" -o BatchMode=yes "$HOST" "cd $REMOTE && DYLD_FRAMEWORK_PATH=$RFW DYLD_LIBRARY_PATH=$RFW perl -e 'alarm 60; exec @ARGV' ./webprobe http://127.0.0.1:$PORT/js/$b.html window.RESULT 20 2>&1 >/dev/null" > "/tmp/webprobe-stderr-$b.log"; echo "stderr of $b kept locally: /tmp/webprobe-stderr-$b.log"
    fi
  done
  ssh -o BatchMode=yes "$HOST" 'kill $(cat /tmp/wkgate-http.pid) 2>/dev/null; rm -f /tmp/wkgate-http.pid'
fi
[ "$SUITE" = js ] && { echo "== webcore gate ($NAME, js): $((ran-fails))/$ran passed"; [ $fails = 0 ]; exit $?; }
for t in "$HERE"/webcore/css/[0-9]*.html; do
  b="$(basename "$t" .html)"; [ -n "$ONLY" ] && [[ "$b" != *$ONLY* ]] && continue; ran=$((ran+1))
  r="$(ssh -o BatchMode=yes "$HOST" "$RUN $REMOTE/css/$b.html window.RESULT 20 2>/dev/null")"
  case "$r" in "PASS "*) echo "PASS $b";; *) echo "FAIL $b: ${r:-<no result / crash>}" | cut -c1-600; fails=$((fails+1));; esac
done
if [ -z "$ONLY" ] || [[ github == *$ONLY* ]]; then
  ran=$((ran+1))
  ssh -o BatchMode=yes "$HOST" "$RUN $REMOTE/github/index.html window.COUNTS 30 2>/dev/null" > "$OUT/github-counts.json"
  if python3 - "$HERE/webcore/github/oracle-counts.json" "$OUT/github-counts.json" <<'PY'
import json,sys
o=json.load(open(sys.argv[1]))
try: s=json.load(open(sys.argv[2]))
except Exception: print("FAIL github-css: no result / crash"); sys.exit(1)
short=[f"{k} {s.get(k,0)}/{v}" for k,v in sorted(o.items()) if s.get(k,0) < 0.9*v]
tot=sum(s.values()); otot=sum(o.values())
if short: print(f"FAIL github-css: {tot}/{otot} style rules; short: " + "; ".join(short)); sys.exit(1)
print(f"PASS github-css ({tot}/{otot} style rules)")
PY
  then :; else fails=$((fails+1)); fi
fi
echo "== webcore gate ($NAME): $((ran-fails))/$ran passed"
[ $fails = 0 ]
