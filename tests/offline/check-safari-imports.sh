#!/bin/bash
# Fails if any symbol that Safari 5.0.5 binds from JavaScriptCore/WebKit is not exported by our frameworks.
# Safari binds most of them lazily, so a missing one only crashes ("dyld: Symbol not found") when Safari first
# reaches the call -- invisible to the page tests. List: tests/offline/webcore/safari505-imports.txt.
#   tests/offline/check-safari-imports.sh [<frameworks dir>]   (default build-610/WebKit.app/Contents/Frameworks/10.6)
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
FW="${1:-$ROOT/build-610/WebKit.app/Contents/Frameworks/10.6}"
LIST="$HERE/webcore/safari505-imports.txt"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
for f in JavaScriptCore WebKit WebKitLegacy WebCore; do
  b="$FW/$f.framework/Versions/A/$f"; [ -f "$b" ] && nm -gU "$b" 2>/dev/null | awk '{print $3}'
done | sort -u > "$TMP/exports"
[ -s "$TMP/exports" ] || { echo "check-safari-imports: no frameworks under $FW"; exit 2; }
missing=0
while read -r lib sym; do
  case "$lib" in ''|\#*) continue ;; esac
  grep -qxF "$sym" "$TMP/exports" || { echo "MISSING ($lib) $sym"; missing=$((missing+1)); }
done < "$LIST"
total=$(grep -vc '^#' "$LIST")
if [ $missing -gt 0 ]; then echo "check-safari-imports: $missing of $total Safari 5.0.5 imports are not exported"; exit 1; fi
echo "check-safari-imports: all $total Safari 5.0.5 imports exported"
