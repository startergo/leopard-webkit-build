#!/bin/bash
# selector-sweep.sh — automated sweep for the 10.7+ selector abort class.
# Methodology: tools/SELECTOR-SWEEP.md. Safe list: tools/selector-sweep-safe.txt.
# Runtime ground truth: tools/selector-probe.m.
#
# What it does:
#   1. Extracts selector-shaped strings from OUR frameworks (WebCore,
#      WebKitLegacy, JavaScriptCore) in the packaged WebKit.app (falls back
#      to build-610/lib).
#   2. Diffs against the 10.6 runtime universe (cached at
#      tools/10.6-runtime-universe.txt — derived from stock 10.6 system
#      frameworks, identical on any 10.6.8 install, so the default sweep
#      needs no target machine).
#      Colon-aware: a candidate "foo" counts as present if the universe has
#      "foo" or "foo:" (single-part selectors are stored with the colon).
#   3. Intersects with tokens from the ObjC(++) platform sources and
#      extracts plausible SEND sites (system-class sends, @selector
#      literals; self/super/Web*/DOM* receivers excluded as ours).
#   4. Subtracts the maintained safe list and reports NEW candidates with
#      file:line — each needs manual classification (see doc §4) and either
#      a fix (probe+fallback) or a new safe-list entry.
#
# Usage:
#   tools/selector-sweep.sh
#       Analyze against the cached universe. No target machine needed.
#
#   SWEEP_TARGET=<ssh-destination> tools/selector-sweep.sh --refresh-universe
#       Regenerate the universe from a reachable 10.6 x86_64 machine (any
#       ssh-able box; nothing about it is baked in). Requires Safari at
#       /Applications/Safari.app there.
#
#   SWEEP_UNIVERSE=<path> tools/selector-sweep.sh
#       Use an alternative universe file (e.g. from a different 10.6 point
#       release).
#
# Exit 0 = report written; "NEW UNGUARDED CANDIDATES: 0" is the clean state.

set -u
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build-610"
APP_FW="$BUILD_DIR/WebKit.app/Contents/Frameworks/10.6"
UNIVERSE="${SWEEP_UNIVERSE:-$PROJECT_ROOT/tools/10.6-runtime-universe.txt}"
SAFE_LIST="$PROJECT_ROOT/tools/selector-sweep-safe.txt"
REPORT="$PROJECT_ROOT/tools/selector-sweep-report.txt"
TARGET="${SWEEP_TARGET:-}"

# Stock 10.6 system locations — identical on every 10.6 install (not
# machine-specific). Keep in sync with selector-probe.m's kFrameworks and
# SELECTOR-SWEEP.md §2; anything outside this set produces false candidates.
SYS_FRAMEWORKS=(
    /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit
    /System/Library/Frameworks/Foundation.framework/Versions/C/Foundation
    /System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore
    /System/Library/Frameworks/CoreData.framework/Versions/A/CoreData
    /System/Library/Frameworks/ApplicationServices.framework/Frameworks/CoreText.framework/CoreText
    /System/Library/Frameworks/ApplicationServices.framework/Versions/A/ApplicationServices
    /System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/HIServices
    /System/Library/Frameworks/SecurityInterface.framework/Versions/A/SecurityInterface
    /System/Library/Frameworks/Quartz.framework/Versions/A/Frameworks/PDFKit.framework/Versions/A/PDFKit
    /System/Library/Frameworks/Quartz.framework/Versions/A/Quartz
    /System/Library/Frameworks/ApplicationServices.framework/Frameworks/ImageIO.framework/ImageIO
    /System/Library/Frameworks/WebKit.framework/Versions/A/WebKit
)

if [ "${1:-}" = "--refresh-universe" ]; then
    if [ -z "$TARGET" ]; then
        echo "usage: SWEEP_TARGET=<ssh-destination> $0 --refresh-universe" >&2
        echo "  <ssh-destination> is any reachable 10.6 x86_64 machine; nothing is hardcoded." >&2
        exit 2
    fi
    echo "[sweep] regenerating 10.6 runtime universe from $TARGET..."
    : > "$UNIVERSE.tmp"
    for fw in "${SYS_FRAMEWORKS[@]}"; do
        ssh "$TARGET" "strings '$fw' 2>/dev/null" >> "$UNIVERSE.tmp" \
            || echo "[sweep] WARN: could not read $fw on target" >&2
    done
    ssh "$TARGET" "strings /Applications/Safari.app/Contents/MacOS/Safari 2>/dev/null" >> "$UNIVERSE.tmp"
    LC_ALL=C sort -u "$UNIVERSE.tmp" > "$UNIVERSE"; rm -f "$UNIVERSE.tmp"
    echo "[sweep] universe: $(wc -l < "$UNIVERSE" | tr -d ' ') unique strings -> $UNIVERSE"
fi

if [ ! -f "$UNIVERSE" ]; then
    cat >&2 <<EOF
[sweep] no universe at $UNIVERSE.
Regenerate it from any 10.6 machine:
    SWEEP_TARGET=<ssh-destination> $0 --refresh-universe
EOF
    exit 1
fi

# Our binaries: prefer the packaged app (what actually ships).
BIN=()
for fw in WebCore WebKitLegacy JavaScriptCore; do
    for candidate in "$APP_FW/$fw.framework/Versions/A/$fw" "$BUILD_DIR/lib/$fw.framework/Versions/A/$fw" "$BUILD_DIR/lib/$fw.framework/Versions/SOVERSION/$fw"; do
        if [ -f "$candidate" ]; then BIN+=("$candidate"); break; fi
    done
done
if [ "${#BIN[@]}" -eq 0 ]; then
    echo "[sweep] no framework binaries found (package first or build)." >&2
    exit 1
fi
echo "[sweep] binaries: ${BIN[*]}"

{ for b in "${BIN[@]}"; do strings "$b"; done; } > /tmp/sweep-ours.$$

/usr/bin/python3 - "$UNIVERSE" "$SAFE_LIST" /tmp/sweep-ours.$$ "$PROJECT_ROOT/sources_610" "$REPORT" <<'PYEOF'
import re, os, sys

universe_path, safe_path, ours_path, src_root, report_path = sys.argv[1:6]
universe = set(l.rstrip('\n') for l in open(universe_path, errors='ignore'))
universe_colon = set(u for u in universe if u.endswith(':'))

def present(sel):
    if sel in universe:
        return True
    # single-part selectors are stored WITH the colon in the runtime
    return sel + ':' in universe_colon or (':' in sel and sel in universe)

selshape = re.compile(r'^[A-Za-z_][A-Za-z0-9_:]{2,64}$')
ours = set(l.strip() for l in open(ours_path, errors='ignore') if selshape.match(l.strip()))

safe = {}      # selector -> category
for line in open(safe_path, errors='ignore'):
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    parts = line.split(None, 2)
    if len(parts) >= 2:
        safe[parts[0]] = parts[1]

cands = set(s for s in ours if not present(s))

roots = ['Source/WebCore/platform/cocoa', 'Source/WebCore/platform/mac',
         'Source/WebCore/platform/graphics/cocoa', 'Source/WebCore/platform/graphics/mac',
         'Source/WebCore/platform/text/mac', 'Source/WebCore/platform/network/cocoa',
         'Source/WebCore/platform/network/mac', 'Source/WebCore/platform/mediastream/mac',
         'Source/WebCore/editing/mac', 'Source/WebCore/page/cocoa',
         'Source/WebKitLegacy/mac']

class_send_re = re.compile(
    r'\[\s*(NS|CI|CA|CT|AV|SF|QL|IK|PDF|Sec|ATSU)[A-Za-z0-9_]*'
    r'(?:\s+[A-Za-z_][A-Za-z0-9_.\]]+){0,2}\s+([A-Za-z_][A-Za-z0-9_]*)')
any_send_recv_re = re.compile(
    r'\[\s*([A-Za-z_][A-Za-z0-9_.\]]*)((?:\s+[A-Za-z_][A-Za-z0-9_.\]]+)*?)\s+([A-Za-z_][A-Za-z0-9_]*)')

hits = {}           # system-class sends of candidate selectors -> sites
unresolved = {}     # variable-receiver sends -> sites (needs eyeball; the
                    # receiver's TYPE decides — usually one of our classes)
scanned = 0

# Classes WE define (their selectors exist at runtime because our code
# implements them). Collected from @implementation/@interface in the
# scanned sources; overlay shim categories appended manually.
our_classes = set(['NSGraphicsContext'])  # LeopardCGContext overlay category (sdk_stubs)
impl_re = re.compile(r'^\s*@(?:implementation|interface)\s+([A-Za-z_][A-Za-z0-9_]*)')

for root in roots:
    for dirpath, _, files in os.walk(os.path.join(src_root, root)):
        for f in files:
            if not f.endswith(('.mm', '.m')):
                continue
            p = os.path.join(dirpath, f)
            rel = os.path.relpath(p, src_root)
            try:
                lines = open(p, errors='ignore').readlines()
            except OSError:
                continue
            scanned += 1
            for line in lines:
                m = impl_re.match(line)
                if m:
                    our_classes.add(m.group(1))
            for i, line in enumerate(lines, 1):
                if '[' not in line and '@selector' not in line:
                    continue
                stripped = line.strip()
                # Skip probe lines, selector literals, comments.
                if 'respondsToSelector' in line or '@selector(' in line or stripped.startswith('//'):
                    continue
                sys_sels = set()
                for m in class_send_re.finditer(line): sys_sels.add(m.group(2))
                for sel in sys_sels & cands:
                    hits.setdefault(sel, []).append(f"{rel}:{i}: {stripped[:90]}")
                # variable-receiver sends: self/super are definitionally ours;
                # Web*/DOM* receivers are our frameworks; everything else is
                # unresolved (receiver type unknown from the line alone).
                for m in any_send_recv_re.finditer(line):
                    recv, sel = m.group(1), m.group(3)
                    if sel not in cands or sel in sys_sels:
                        continue
                    if recv in ('self', 'super') or recv in our_classes or recv.startswith(('Web', 'DOM', '_Web')):
                        continue
                    unresolved.setdefault(sel, []).append(f"{rel}:{i}: {stripped[:90]}")

new_hits = {s: v for s, v in hits.items() if s.split(':')[0] not in safe and s not in safe}
known_hits = {s: v for s, v in hits.items() if s in safe or s.split(':')[0] in safe}

with open(report_path, 'w') as r:
    r.write(f"selector-sweep report — sources scanned: {scanned} ObjC files\n")
    r.write(f"candidates absent from 10.6 runtime: {len(cands)}; "
            f"system-class send-sites: {len(hits)}; "
            f"already in safe list: {len(known_hits)}; "
            f"NEW needing classification: {len(new_hits)}; "
            f"UNRESOLVED variable-receiver sends: {len(unresolved)}\n\n")
    r.write("== NEW UNGUARDED CANDIDATES (system-class sends) ==\n")
    for sel in sorted(new_hits):
        r.write(f"### {sel}\n")
        for site in new_hits[sel][:5]:
            r.write(f"    {site}\n")
        if len(new_hits[sel]) > 5:
            r.write(f"    (+{len(new_hits[sel])-5} more)\n")
        r.write("\n")
    r.write("\n== UNRESOLVED (variable receivers — classify by receiver type; "
            "self/super/Web*/DOM* already excluded) ==\n")
    for sel in sorted(unresolved):
        r.write(f"### {sel}\n")
        for site in unresolved[sel][:3]:
            r.write(f"    {site}\n")
        if len(unresolved[sel]) > 3:
            r.write(f"    (+{len(unresolved[sel])-3} more)\n")
    r.write("\n-- classified-as-safe this run (in selector-sweep-safe.txt) --\n")
    for sel in sorted(known_hits):
        r.write(f"    {sel}  [{safe.get(sel) or safe.get(sel.split(':')[0])}]\n")

print(open(report_path).read()[:2000])
print(f"[sweep] full report: {report_path}")
print(f"[sweep] NEW UNGUARDED CANDIDATES: {len(new_hits)}")
PYEOF
rm -f /tmp/sweep-ours.$$
