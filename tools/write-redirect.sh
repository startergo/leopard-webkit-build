#!/bin/sh
# write-redirect.sh <source-header> <forwarding-header>: make <forwarding-header> a one-line
# `#include "<source-header>"`, writing only when the content differs (ninja restat then skips dependents).
line="#include \"$1\""
[ "$(cat "$2" 2>/dev/null)" = "$line" ] && exit 0
mkdir -p "$(dirname "$2")" && printf '%s\n' "$line" > "$2"
