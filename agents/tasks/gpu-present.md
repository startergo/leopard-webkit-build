# Task: gpu-present — YUV→RGB conversion and scaling of every video frame on the GPU, no readback

Worktree sources_610/wt/gpu-present, branch ffmpeg/gpu-present (from main 1efc69d3ea).
Gate: WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/gpu-present --suite js --only "<N>-"
(add WEBPROBE_STDERR=1 to keep the browser's stderr in /tmp/webprobe-stderr-<page>.log). --suite all for the full run.

## Where things are
- Every decoded video frame reaches Source/WebCore/platform/graphics/ffmpeg/FFmpegPresentPipeline.h
  (pushFrame(AVFrame*, pts), pullAndPresentToLayer(currentTime), resetForSeek, layer(), queue accounting).
- Default implementation FFmpegDirectPresentPipeline.mm: per frame, libyuv YUV→BGRA on the CPU into a pooled BGRA
  IOSurface, then layer.contents = surface (CoreAnimation only composites). That CPU conversion is what this task
  removes.
- FFmpegGLPresentPipeline.mm (LEOPARD_GL_PRESENT=1, USE(GSTREAMER_GL) only): uploads Y/U/V planes, converts in a GLSL
  shader, then glReadPixels + byte-swap back to the CPU — the same mistake WebGL had.
- The fix that worked for WebGL (main commit 22c7fa0c9e, Source/WebCore/platform/graphics/cocoa/WebGLLayer.mm): on
  10.6 a CAOpenGLLayer subclass draws GPU textures straight into CoreAnimation, no readback. WebGL Aquarium went
  14 -> 30 fps on the Mac mini 9400M. Read it: pixel-format choice (CA's default format could NOT share with another
  context on the 10.6 NVIDIA driver — use one known-good format), texture orientation vs the layer's Y flip.
- Frame selection and pacing (CVDisplayLink, currentTime, queue caps) live in the existing pipeline and
  MediaPlayerPrivateFFmpeg; keep their contract.

## Goal
1. New FFmpegCAGLPresentPipeline (FFmpegPresentPipeline implementation, cocoa, NOT dependent on GStreamer):
   - layer() is a CAOpenGLLayer subclass. Frames queue as AVFrame refs (no CPU conversion on push).
   - On draw: upload the frame's planes (I420/YV12/NV12 and 10-bit/semi-planar where FFmpeg gives them; at least
     what H.264/VP9/AV1 software decode and Widevine I420 produce) as GL_LUMINANCE / GL_LUMINANCE_ALPHA textures
     (GL_TEXTURE_RECTANGLE_ARB is fine on 10.6), convert in a GLSL 1.20 shader with the right matrix (BT.601 vs
     BT.709 from the frame's colorspace, limited vs full range), and draw a scaled quad into the layer. No glReadPixels.
   - Upload efficiency: reuse textures, glTexSubImage2D, GL_UNPACK_ROW_LENGTH for strides, and
     GL_APPLE_client_storage + GL_APPLE_texture_range (or a PBO) if measured faster on the 9400M.
   - Drawing driven the way the current pipeline is driven (display link → pullAndPresentToLayer picks the frame,
     then setNeedsDisplay), or an asynchronous CAOpenGLLayer whose canDrawInCGLContext answers "new frame ready" —
     pick one, say why, keep A/V sync no worse (gate pages measure it).
2. Make it the default on 10.6 when the GL setup succeeds; fall back to FFmpegDirectPresentPipeline automatically if
   it does not (context/share/shader failure logged), and keep an escape hatch
   (defaults write <app> WebKitVideoGPUPresent -bool NO and/or env LEOPARD_DIRECT_PRESENT=1).
3. Keep an API that later work can feed directly with GPU textures (a planned VDA hardware-decode task will hand over
   2vuy IOSurfaces via CGLTexImageIOSurface2D + GL_YCBCR_422_APPLE): structure the shader/upload code so a
   "frame already on the GPU" source can plug in. Do not implement VDA here.

## Measure (report numbers)
CPU % of the browser process on the 2-core macmini (ps, NOT lsof), old vs new pipeline, same page, 30 s each:
- an H.264 720p and 1080p clip (progressive mp4 from tests/offline/webcore/js/media or generated with ffmpeg),
- a VP9 MSE page (gate YouTube pages 86-89 media), and frames presented/dropped (getVideoPlaybackQuality).
Window must be visible for a real measurement: use WEBPROBE_SHOW=1 ONLY for these timed runs and keep them short — the
user works on that machine; never open Safari or other apps there.

## Acceptance
Full --suite all on macmini: no new FAILs vs main (baseline flakes 85/93/94/96/99; 114 is currently flaky on main —
not yours). YouTube 86-89/102/105/106 and HLS 101/109-113 PASS 3x. Picture correct: add a gate page (next free number
>= 116) that plays a generated clip with known colour bars / a moving marker and checks via getVideoPlaybackQuality
that frames are presented; and do a one-time visual check by screenshot (screencapture on macmini, sent back with
scp, then deleted there) that colours and orientation match the old pipeline — report it.

## Hard constraints
NEVER run lsof on macmini (kernel panic). No Safari/tabs/apps on macmini. 10.6 toolchain (no C++20, WTF::Optional),
GLSL 1.20 / OpenGL 2.1 on the 9400M. YouTube must NEVER regress. Commit by explicit path; never --clean with
uncommitted work. Another worker (eme-widevine stage 4) edits platform/graphics/ffmpeg/ too — touch only the present
pipeline files, the pipeline selection in MediaPlayerPrivateFFmpeg.cpp, and new files; keep pushFrame's contract.

## Writable area
Source/WebCore/platform/graphics/ffmpeg/FFmpeg*PresentPipeline*.{h,mm}, FFmpegPresentBridge.*, new files beside them,
the pipeline-selection block of MediaPlayerPrivateFFmpeg.cpp, PlatformMac.cmake / SourcesCocoa.txt,
tests/offline/webcore/js/116-* (heredoc) + media for it. Else MANUAL.

## Done
FINAL REPORT (first line FINAL REPORT): design, formats handled, colour matrices, measured CPU before/after per clip,
frames presented/dropped, screenshot verdict, gate output, MANUAL items, how a VDA source plugs in.
