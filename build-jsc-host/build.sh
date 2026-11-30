#!/bin/bash
# Host (Apple Silicon, modern macOS) JavaScriptCore shell from a 610 source tree.
# Usage: build-jsc-host/build.sh <source-tree> <build-dir>
set -e
SRC="${1:-$(cd "$(dirname "$0")/.." && pwd)/sources_610}"
OUT="${2:-$(cd "$(dirname "$0")" && pwd)/out}"
mkdir -p "$OUT"
if [ ! -f "$OUT/build.ninja" ]; then
  cmake -S "$SRC" -B "$OUT" -G Ninja -DPORT=JSCOnly -DCMAKE_BUILD_TYPE=Release ${JSC_HOST_ARCH:+-DCMAKE_OSX_ARCHITECTURES=$JSC_HOST_ARCH} -DCMAKE_OSX_SYSROOT=$(xcrun --show-sdk-path) -DDEVELOPER_MODE=ON \
        -DCMAKE_CXX_FLAGS="-Wno-error -Wno-deprecated-declarations -Wno-missing-template-arg-list-after-template-kw -Wno-enum-constexpr-conversion -Wno-deprecated-builtins -Wno-incompatible-function-pointer-types -Wno-int-conversion -Wno-vla-cxx-extension" -DCMAKE_C_FLAGS="-Wno-error" > "$OUT/configure.log" 2>&1
fi
ninja -C "$OUT" jsc
