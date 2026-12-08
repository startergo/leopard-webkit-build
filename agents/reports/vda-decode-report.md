FINAL REPORT

## What is implemented (branch `ffmpeg/vda-decode`, HEAD `5f8a5996ab`, tree clean)

**1. `Source/WebCore/platform/graphics/ffmpeg/FFmpegVDADecoder.h` (new, header-only, no source-list change)**
- `FFmpegVDADecoder`: dlopen(`VideoDecodeAcceleration.framework`) + dlsym for `VDADecoderCreate/Decode/Flush/Destroy` and the four `kVDADecoderConfiguration_*` keys (weak against 10.6.0–10.6.2). Session created with `'avc1'` source format and a boxed `'2vuy'` destination pixel buffer (IOSurface-backed) — no 420v, so no per-frame driver blit.
- `submit()`: copies the AVCC sample bytes into the frame-info dictionary and sets the pts as an explicit **microseconds** CFNumber (PowerFox lesson 1). Tiny callback (lesson 6): retain CVPixelBuffer, push to a lock-free-ish mutex queue capped at 64, return. `popFrame()`, `flush()` (`kVDADecoderFlush_EmitFrames`), `destroy()` marks the shared output dead so a late callback cannot touch a freed decoder (refCon race avoided).
- `vdaWrapPixelBuffer()`: wraps the CVPixelBuffer in an AVFrame `data[3]` (the new frame kind), always releasing the pixel buffer on error paths.

**2. `FFmpegDemuxer.{h,cpp}`** — `createVdaDecoderIfNeeded` (on the first keyframe when extradata is avcC; Annex-B/TS stays on software — lesson 8), a VDA branch in `decodeVideoPacketLocked`, `vdaCollectFramesLocked` (min-pts reorder window, bounded by `m_vdaReorderPending` so B-frames come out in pts order), `vdaFlushLocked`, `vdaReleaseLocked`, `resetVideoDecoderIfActive` (seek: `VDADecoderFlush`, session kept — lesson 5), `destroyVideoDecoderIfActive`, EOS drain. Software decode is the silent fallback on any failure, logged once per stream with the reason.

**3. `FFmpegCAGLPresentPipeline.mm`** — texture layouts 3/4: `CGLTexImageIOSurface2D(ctx, GL_TEXTURE_RECTANGLE_ARB, GL_RGB8, w, h, GL_RGB_422_APPLE, type, surface, 0)` with `u_planeScale[0] = (0.5, 1)`; the fragment shader does the 422 unpack (`yuv = layout 3 ? .grb : .rgb`) and feeds the existing BT.601/709 limited/full matrix. Zero-copy, no CPU colour conversion.

**4. `FFmpegDirectPresentPipeline.mm`** — 2vuy → `libyuv UYVYToARGB` → BGRA IOSurface, so `LEOPARD_DIRECT_PRESENT=1` still shows VDA frames.

**5. `.agent/117-vda-decode.html`** — gate page: H.264 High clip with B-frames; checks presented frames, monotonic `currentTime`, a seek, and that the hw decoder was chosen (log line hook).

**6. `agent_report.md`** — full design, API citations, MANUAL items, measurement/acceptance procedures.

## Escape hatches
`LEOPARD_SOFTWARE_DECODE=1` (env), `com.apple.Safari WebKitVideoHardwareDecode = NO` (pref), both checked at decoder creation.

## What I could NOT verify (no build, no 10.6 runtime)
- **Nothing has been built.** The only build log (`/tmp/vda-build.log`, Dec 7 20:34) is from a pre-VDA tree and is stale. Real-flags `-fsyntax-only` on HEAD passes with exit 0 / 0 errors for `FFmpegDemuxer.cpp`, `FFmpegCAGLPresentPipeline.mm`, `FFmpegDirectPresentPipeline.mm`; link and runtime are unverified.
- **422 byte order is unverified** (`GL_UNSIGNED_SHORT_8_8_REV_APPLE` + layout 3 is the default). The spec text is not on this machine and two readings are possible; a wrong default shows as swapped red/blue. `LEOPARD_VDA_422_REV=0` selects the other order at runtime, no rebuild — the colour check decides.
- VDA session creation on the 9400M, callback throughput at ≥48 fps, and flush/reorder behaviour under real B-frame streams.

## MANUAL items (outside my writable area)
1. `tests/offline/gpu-colour-check.sh` — re-encode `media/gpu/bars.mp4` and `bars709.mp4` as **H.264 High** (currently Constrained Baseline) and compare VDA vs `LEOPARD_SOFTWARE_DECODE=1` (max per-channel diff ≤ 8, no black frame); a `LEOPARD_VDA_422_REV=0` run should show swapped colours if the default is right.
2. Build + gate runs (BUILD REQUEST is at the end of `.agent/LEDGER.md`): full build, then `--only "116-"` and `WEBPROBE_STDERR=1 --only "117-"`; send me `grep -E "error:|FAILED" /tmp/vda-build.log | grep -v nullable`, and `grep -E "\[FFmpeg VDA\]|hardware decode" /tmp/webprobe-stderr-117-vda-decode.log`.

## Still needed from the supervisor
Build/link; gate 116/117; colour check; CPU % measurements (720p/1080p, VDA vs software, plus WindowServer); full `--suite all` vs main; the 30× create/destroy resolution-switch test.
