# Task: vda-decode — hardware H.264 decode (VideoDecodeAcceleration) for unencrypted video on 10.6

Worktree sources_610/wt/vda-decode, branch ffmpeg/vda-decode (from main 760fbc132a, which has the GPU present path).
Build: WK_BROWSER_SOURCE_DIR=$PWD/sources_610/wt/vda-decode WK_BROWSER_BUILD_DIR=$PWD/build-610-vda-decode ./build_610.sh --no-dmg
  (first build is a full build, ~45 min; later ones are incremental).
Gate: WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/vda-decode --suite js --only "<N>-" --no-build
  (WEBPROBE_STDERR=1 keeps the browser's stderr in /tmp/webprobe-stderr-<page>.log). --suite all for the full run.
ALWAYS pass WK_TEST_HOST=macmini (the default host is another machine).

## Why
Measured on the Mac mini (Macmini3,1, GeForce 9400M, 2 cores), browser process, % of one core: 1080p30 H.264 is 64% with
the GPU present path, 75% without; 720p30 is 34%. Almost all of what remains is FFmpeg's software H.264 decode. The 9400M
has a VP3 PureVideo decoder that 10.6 exposes through VideoDecodeAcceleration.framework (VDADecoderCreate etc.).

## Where things are
- Software decode: Source/WebCore/platform/graphics/ffmpeg/ — FFmpegDemuxer (video decoder create/decode/drain;
  MSE and progressive), MediaPlayerPrivateFFmpeg.cpp (pipeline selection, createVideoPresentPipeline()).
- Present: FFmpegPresentPipeline.h interface; FFmpegCAGLPresentPipeline.mm is the default (CAOpenGLLayer + GLSL 1.20,
  Y/U/V planes as GL_TEXTURE_RECTANGLE_ARB textures, shader colour matrix M * (yuv - offset), BT.601/709, limited/full).
  It was built so a "frame already on the GPU" source can plug in. FFmpegDirectPresentPipeline.mm is the CPU fallback
  (libyuv -> BGRA IOSurface -> layer.contents).
- Widevine video is decoded inside the CDM (DecryptAndDecodeFrame) and is NOT in scope: protected video stays as is.

## Lessons from the PowerFox (Firefox backport) VDA work on this exact machine — read before designing
1. Timestamps: VDA's frame-info dictionary values must be your own explicit units (microseconds) — PowerFox passed
   media-timescale ticks by accident and corrupted every pts, stalling video at 1-2 s.
2. Ask for native 2vuy output (kCVPixelFormatType_422YpCbCr8, with kIOSurfaceIsGlobal / an IOSurface-backed
   CVPixelBuffer). 420v is accepted but makes VideoToolbox insert a per-frame software 2vuy->420v blit that halves
   throughput.
3. CoreAnimation on 10.6 cannot display VDA's YUV IOSurfaces directly. PowerFox converted each frame on the CPU with
   libyuv; we have a GPU present path, so do NOT do that: bind the 2vuy IOSurface as a texture with
   CGLTexImageIOSurface2D(ctx, GL_TEXTURE_RECTANGLE_ARB, GL_RGB8, w, h, GL_YCBCR_422_APPLE,
   GL_UNSIGNED_SHORT_8_8_APPLE (or _REV — check byte order with the colour check), surface, 0) in the CAOpenGLLayer's
   context and convert in the shader (zero-copy). Only if that cannot work, upload the CVPixelBuffer's bytes with
   glTexSubImage2D(GL_YCBCR_422_APPLE) — still no CPU colour conversion.
4. On the 9400M VDA sessions create for High profile; Main profile (YouTube's 480p rungs) is refused with -12473.
   Fall back to software for whatever VDA refuses — per stream, silently, logged once.
5. After many create/destroy cycles (adaptive bitrate switching) creation can fail -12473 until a fresh process.
   Keep one long-lived session per stream where possible, retry with backoff, then fall back to software.
6. The single VDA callback thread serialises the driver's work with whatever you do in the callback: keep the callback
   tiny (retain the CVPixelBuffer, enqueue, return). PowerFox desynced above ~48 fps by converting in the callback.
7. Standalone VDA test programs are NOT trustworthy on 10.6: VDADecoderCreate returned -12473 in every standalone
   process (even a real .app with a CGL context) while the same config worked inside the browser. Test inside
   webprobe/the browser only.
8. VDA wants avcC (from the container's extradata) at create time and AVCC (length-prefixed) samples, not Annex B.
   HLS/TS gives Annex B: convert (or build avcC from SPS/PPS) for those streams, or leave TS on software.

## Goal
1. A VDA decode path for H.264 (avc1/avc3) in FFmpegDemuxer's video decode, used for progressive mp4, MSE (fMP4) and
   HLS where the stream allows it; software FFmpeg decode remains the automatic fallback (VDA create failure,
   unsupported profile/level, decode error, >48 fps if the callback can't keep up, odd sizes).
2. Decoded frames reach the GPU present pipeline as 2vuy IOSurfaces (new frame kind next to AVFrame planes; the
   shader gains a 422 path) — no CPU colour conversion, no readback. Direct (CPU) pipeline fallback when GPU present
   is off: convert there (libyuv UYVYToARGB) so LEOPARD_DIRECT_PRESENT=1 still shows video.
3. Correct ordering: VDA outputs in decode order unless you set kVDADecoderDecodeFlags_DontEmitFrame / use the
   reorder in the callback — B-frames (High profile) must be presented in pts order. Seek/flush (VDADecoderFlush)
   must work with the existing resetForSeek contract.
4. Escape hatch: defaults write com.apple.Safari WebKitVideoHardwareDecode -bool NO and env LEOPARD_SOFTWARE_DECODE=1.
   Log once per stream which decoder was chosen and why.

## Measure (report numbers)
CPU % of the browser process on the Mac mini, software vs VDA, same clips, using the existing tooling:
- /tmp/gpuperf-remote.sh-style runs: tests/offline/webcore/js/gpu-perf.html?v=perf720.mp4 and perf1080.mp4 (generate
  them with ffmpeg testsrc2 H.264 High if missing: they are gitignored), WEBPROBE_SHOW=1, 22 s, ps cputime delta over
  12 s; also WindowServer CPU. Report decoded/dropped frames too.
- one MSE H.264 page (gate 96 / 79-series media) and one HLS page.
WEBPROBE_SHOW=1 ONLY for these short timed runs — the user works on that machine; never open Safari or other apps.

## Acceptance (all required)
- Pixels: tests/offline/gpu-colour-check.sh compares GPU vs Direct by screenshot. Extend it (or add a sibling) to compare
  VDA-decoded bars against software-decoded bars: WK_TEST_HOST=macmini, both media/gpu/bars.mp4 and bars709.mp4 encoded
  as H.264 High (re-encode if they are not High), max per-channel diff <= 8, no black frame. Page 116 alone is NOT
  enough — it passed while the GPU path drew pure black. Report the numbers.
- A new gate page (next free number, >= 117) that plays an H.264 High clip with B-frames and checks presented frames,
  monotonically increasing currentTime, a seek, and (via a test hook or log line) that VDA was actually used.
- Full --suite all on macmini: no new FAILs vs main (known flakes 85/93/94/96/99/102). YouTube pages 86-89/102/105/106,
  HLS 101/109-113, EME 108/114/115 PASS 3x. Widevine online test unchanged.
- Repeat a VDA stream create/destroy 30x (resolution switches) without the process ending up stuck on software.

## Hard constraints
NEVER run lsof on macmini (kernel panic). No Safari/tabs/apps on macmini. 10.6 toolchain (no C++20, WTF::Optional),
OpenGL 2.1 / GLSL 1.20 on the 9400M; VideoDecodeAcceleration.framework is 10.6.3+ (load it weakly / dlopen so the
frameworks still load if it is absent). Every Objective-C method you call must exist on 10.6 (check the 10.6 SDK headers'
availability macros; there is a runtime fallback layer in patches-610/overlay/leopard_selector_compat.m, do not rely on
it for new code). YouTube must NEVER regress. Commit by explicit path; never --clean with uncommitted work. Write your
final report to agent_report.md in the worktree.
