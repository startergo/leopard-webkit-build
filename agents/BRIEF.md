# leopard-webkit-build FFmpeg media backend — brief for GLM task agents

Goal: make HTML5 **MSE** video/audio playback work correctly on Mac OS X 10.6 Snow
Leopard through the FFmpeg media backend. The video present path (FFmpeg decode →
libyuv YUV→BGRA → pooled BGRA IOSurface → CALayer.contents, paced by CVDisplayLink)
is already working for MSE after being un-gated from USE(GSTREAMER_GL). Your task file
names the specific gap you own.

## You EDIT + COMMIT + REPORT — you do NOT build

The build (`./build_610.sh`) lives in the OUTER repo (one level above your worktree's
repo) and drives a single shared `build-610/` output against the `sources_610` tree.
A worktree cannot build in isolation, and there is exactly one 10.6 test machine with
one browser instance — so building, deploying and running video is SERIAL and done by
the human supervisor (with Claude), not by you. Do not run build_610.sh, ninja, cmake,
rsync, ssh, osascript, or launch any app — they are blocked and will be refused.

Because you cannot build-verify, verify by careful reading instead: re-read each edited
region; check every FFmpeg API signature against the headers; confirm types, includes,
and namespaces. In your report, state clearly what you could NOT verify so the
supervisor knows what to watch at build/run time.

## Where you work

* Your worktree: a checkout of the `sources_610` WebKit tree, on branch `ffmpeg/<task>`.
  Work ONLY inside it (it is the cwd of every tool call).
* Writable area — EDIT ONLY files under:
      Source/WebCore/platform/graphics/ffmpeg/
  A change that truly needs a file outside this dir is a MANUAL item: do NOT edit it;
  describe it in your report (file + exact change + reason).
* Commit on your branch, staging by EXPLICIT path (never `git add -A` / `git add .`):
      git add Source/WebCore/platform/graphics/ffmpeg/<file> && git commit -m "<task>: ..."
  No push, no merge, no rebase, no touching other branches/worktrees.
* FFmpeg headers to check signatures against live under the outer repo's dist dir; from
  your worktree you can read them via the demuxer/decoder includes already in the code,
  or `find .. -path '*ffmpeg*/include/libav*' -name '*.h'` (read-only).

## The FFmpeg media backend (files in your writable area)

* `MediaPlayerPrivateFFmpeg.{cpp,h}` — the MediaPlayer engine. Registered for MSE only
  (`supportsType` returns IsNotSupported unless `parameters.isMediaSource`). Owns the
  demuxer worker thread, the decode loop, the present pipeline pointer
  (`m_presentPipeline`, base type `FFmpegPresentPipeline`), the CVDisplayLink, clock,
  and `enqueueDecodedFrame` / `presentFromDisplayLink`.
* `FFmpegPresentPipeline.h` — abstract present interface (pushFrame, pullAndPresentToLayer,
  layer, displayedPts, hasRoomForTime, resetForSeek, decodedQueueSize/Depth, ...).
* `FFmpegDirectPresentPipeline.{mm,h}` — DEFAULT present path: libyuv YUV→BGRA into a
  triple-buffered pooled BGRA IOSurface, publishes via `layer.contents` under a
  CATransaction on the CVDisplayLink thread. (FFmpegGLPresentPipeline is the
  LEOPARD_GL_PRESENT=1 fallback — not your concern unless your task says so.)
* `FFmpegDemuxer.{cpp,h}` — avio-backed demuxer worker: ring buffer fed by appended MSE
  bytes, av_read_frame loop, per-track sample emission, seek/reset.
* `SourceBufferPrivateFFmpeg.{cpp,h}` — MSE SourceBuffer: appendBuffer, init-segment
  parsing, track buffers, enqueue/ready-for-more, clearMediaSource teardown.
* `MediaSourcePrivateFFmpeg.{cpp,h}`, `MediaSampleFFmpeg.{cpp,h}`, `FFmpegfMP4Parser.{cpp,h}`,
  `FFmpegMalloc.c` — supporting pieces (your task file says if you own one).

## Reference design

GStreamer's WK media backend is the reference for how the equivalent is done
(MediaPlayerPrivateGStreamer, MediaSourceGStreamer, AudioTrackPrivateGStreamer, etc.,
under Source/WebCore/platform/graphics/gstreamer/ and .../mediastream). Read it, adapt
the approach to the FFmpeg + IOSurface/CoreAudio world, and cite what you reused.

## 10.6 constraints (this is Snow Leopard, 2009)

* 10.6 SDK only. No APIs newer than 10.6 without a runtime guard
  (`respondsToSelector:` for ObjC, `kCFCoreFoundationVersionNumber < 600` for C/CF).
* ImageIO cannot decode WebP/HEIC/AVIF (irrelevant to decode, which is FFmpeg's job).
* Audio output on 10.6: CoreAudio (AudioUnit / default output unit) or AudioQueue —
  both are 10.6-era and appropriate. AVFoundation/AVAudioEngine are NOT available.

## Definition of done (A1)

* Every function you add/change has a real implementation (no stubs), signatures checked
  against the FFmpeg headers.
* All work committed to your `ffmpeg/<task>` branch, files staged by explicit path.
* Final report: files + functions changed, FFmpeg/CoreAudio APIs used (with header
  citations), any MANUAL items outside your writable area, and an explicit list of what
  needs build/runtime verification by the supervisor (you could not build or test).
