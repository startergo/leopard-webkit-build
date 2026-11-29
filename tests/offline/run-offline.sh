#!/bin/bash
# Offline FFmpeg media-path tests for leopard-webkit-build. Runs on the HOST (native
# arm64, Homebrew FFmpeg + in-tree libyuv) — NO x86_64/10.6/Safari/slmacpro needed.
# Verifies the portable decode/convert/malloc logic; on-screen compositing, pacing,
# CoreAudio and the 10.6 runtime remain slmacpro's job.
#
#   tests/offline/run-offline.sh [SOURCE_DIR]
# SOURCE_DIR: the sources_610 checkout to test (default: ../../sources_610 from here,
#             i.e. the mainline tree). Pass a worktree to test a worker's branch:
#   tests/offline/run-offline.sh sources_610/wt/ffmpegmalloc
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SRC="${1:-$ROOT/sources_610}"
SRC="$(cd "$SRC" 2>/dev/null && pwd)" || { echo "no such SOURCE_DIR: ${1:-}"; exit 2; }
FFM="$SRC/Source/WebCore/platform/graphics/ffmpeg"
LIBYUV="$SRC/Source/ThirdParty/libyuv"
DISTINC="$ROOT/dist/ffmpeg-4-x86_64/include"     # headers (arch-independent) to check signatures against

# Native FFmpeg for the decode probe (host arm64).
BREW_FF="$(brew --prefix ffmpeg 2>/dev/null)"; [ -n "$BREW_FF" ] || BREW_FF="/opt/homebrew/opt/ffmpeg"
FF_INC="$BREW_FF/include"; FF_LIB="$BREW_FF/lib"

OUT="$HERE/_out"; mkdir -p "$OUT"
pass=0; fail=0
ok(){ echo "PASS: $1"; pass=$((pass+1)); }
no(){ echo "FAIL: $1"; fail=$((fail+1)); }

echo "== offline tests for: ${SRC#$ROOT/}"
echo

# --- Test 1: FFmpegMalloc.c signatures vs the real libavutil/mem.h (compile test) ---
echo "--- [1] ffmpegmalloc signature check ---"
if [ -f "$FFM/FFmpegMalloc.c" ]; then
  if clang -c -I"$DISTINC" -DFFMPEGMALLOC_SRC="\"$FFM/FFmpegMalloc.c\"" \
       "$HERE/ffmpegmalloc_sigcheck.c" -o "$OUT/sigcheck.o" 2> "$OUT/sigcheck.err"; then
    ok "FFmpegMalloc.c signatures match libavutil/mem.h"
  else
    no "FFmpegMalloc.c signature/redefinition errors:"; sed 's/^/    /' "$OUT/sigcheck.err" | head -30
  fi
else
  echo "    (skip: no FFmpegMalloc.c in this tree)"
fi
echo

# --- Test 2: decode + libyuv BGRA conversion vs golden (host decode probe) ---
echo "--- [2] decode + libyuv BGRA conversion vs golden ---"
CLIP="$HERE/clips/testsrc_vp9.webm"; GOLD="$HERE/golden/testsrc_vp9.bgra"
if [ ! -f "$FF_LIB/libavcodec.dylib" ]; then
  echo "    (skip: no native ffmpeg at $FF_LIB — brew install ffmpeg)"
elif [ ! -f "$CLIP" ] || [ ! -f "$GOLD" ]; then
  echo "    (skip: missing clip/golden; regenerate with make-golden.sh)"
else
  # compile the in-tree libyuv units the real path uses + the probe, all native.
  LYSRC="$LIBYUV/source"
  # Compile the portable + arm64-NEON libyuv units (skip x86 _gcc / win / msa / mmi /
  # lsx / lasx / jpeg units that don't apply on the native arm64 host).
  LYU=""
  for u in convert convert_argb convert_from convert_from_argb convert_to_argb convert_to_i420 \
           planar_functions row_common row_any row_neon64 scale scale_any scale_common scale_neon64 \
           scale_argb scale_uv scale_rgb rotate rotate_any rotate_common rotate_neon64 rotate_argb \
           cpu_id video_common compare compare_common compare_neon64; do
    [ -f "$LYSRC/$u.cc" ] && LYU="$LYU $LYSRC/$u.cc"
  done
  if clang++ -std=c++17 -O2 -DLIBYUV_DISABLE_SME -I"$FF_INC" -I"$LIBYUV/include" \
       "$HERE/ffmpeg_decode_probe.cpp" $LYU \
       -L"$FF_LIB" -lavcodec -lavformat -lavutil \
       -o "$OUT/decode_probe" 2> "$OUT/probe_build.err"; then
    if "$OUT/decode_probe" "$CLIP" "$GOLD" > "$OUT/probe.out" 2>&1; then
      ok "decode+convert matches golden"; sed 's/^/    /' "$OUT/probe.out"
    else
      no "decode+convert mismatch:"; sed 's/^/    /' "$OUT/probe.out"
    fi
  else
    no "decode probe failed to build:"; sed 's/^/    /' "$OUT/probe_build.err" | head -30
  fi
fi
echo

# --- Test 3: audio decode + swresample -> s16 PCM vs golden ---
echo "--- [3] audio decode + PCM (swresample) vs golden ---"
ACLIP="$HERE/clips/testtone_opus.webm"; AGOLD="$HERE/golden/testtone_opus.s16le"
if [ ! -f "$FF_LIB/libswresample.dylib" ]; then
  echo "    (skip: no native libswresample at $FF_LIB)"
elif [ ! -f "$ACLIP" ] || [ ! -f "$AGOLD" ]; then
  echo "    (skip: missing audio clip/golden; regenerate with make-golden.sh)"
else
  if clang++ -std=c++17 -O2 -I"$FF_INC" "$HERE/ffmpeg_audio_probe.cpp" \
       -L"$FF_LIB" -lavcodec -lavformat -lavutil -lswresample \
       -o "$OUT/audio_probe" 2> "$OUT/audio_build.err"; then
    if "$OUT/audio_probe" "$ACLIP" "$AGOLD" > "$OUT/audio.out" 2>&1; then
      ok "audio decode+PCM matches golden"; sed 's/^/    /' "$OUT/audio.out"
    else
      no "audio decode+PCM mismatch:"; sed 's/^/    /' "$OUT/audio.out"
    fi
  else
    no "audio probe failed to build:"; sed 's/^/    /' "$OUT/audio_build.err" | head -30
  fi
fi
echo

echo "== offline summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
