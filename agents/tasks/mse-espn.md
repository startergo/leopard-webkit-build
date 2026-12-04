# Task: mse-espn - ESPN clips freeze or "fast-forward" (H.264 fMP4 via MSE, seek at start of playback)

## Evidence (system.log of Safari on the 10.6 Mac Pro, ESPN clip overlay player, 2026-12-03 22:06)
- SourceBuffers: video/mp4 codecs="avc1.64001f" (H.264 High, B-frames) + audio AAC 48 kHz; 2 s fragments, HLS fMP4.
- Clip 1: right after the first appends the page seeks to 0.068 s (first buffered time). Log:
    direct pipeline: resetForSeek pts=0.068s - dropped 3 queued frames
    AUDIO flush: dropping 188 parked packets;  VIDEO flush(seek): dropping 52 parked packets (488195 B), decoder flushed
    [FFmpeg MSE seek-back] 0.068s is inside buffered: replaying track buffers
    enqueueSample ... pts=0.577 sync=1 -> parked ... pts=2.710 -> parked
    seek-back live sample for track 2 -> replay off for this track
  i.e. a seek to the very start throws away packets the demuxer had ALREADY parsed for the target, then the seek-back
  replay (merged today, see ../../../agents/archive/mse-seek-back-report.md) re-feeds part of them from WebCore's track
  buffers and hands over to live packets mid-stream. User sees freezes or the video running fast ("fast forward").
- Clip 2: the first VIDEO fragment's range parsed as [2.04964e+14, ...]: a negative version-1 tfdt (two's complement)
  read as uint64. FIXED on mainline before you start (FFmpegfMP4Parser.cpp parseMediaFragment reads it as int64) - keep it.

## Goal
Seeks into data that is already parsed and queued (the common "seek to buffered.start(0)" at startup, and small seeks)
must not discard it: play from the target with no gap, no duplicate frames, A/V in sync, normal speed. Find the actual
cause of the speed-up (duplicates from replay+live overlap? replay/live hand-over gap with the clock running? the
seek flush + replay racing the pump?) and fix it at the root. Options to consider: (a) when the target is at/after the
head of the parked FIFO and the parked data covers it, skip-to-keyframe in place instead of flushing; (b) make the
replay hand-over exact (replay stops at the first live pts, live packets older than the last replayed pts are dropped);
(c) a seek whose target equals the current position within a frame is a no-op for the pipeline.

## Tests (EXCEPTION to the read-only rule: write NEW files straight into the gate)
../../../tests/offline/webcore/js/96-mse-h264-startup-seek.html (+ media under media/h264bf/): H.264 High with
B-frames (ffmpeg -c:v libx264 -profile:v high -bf 3 -g 60, AAC 48 kHz), 2 s fMP4/DASH segments, separate video and
audio SourceBuffers, ESPN-shaped: first video fragment with a slightly NEGATIVE tfdt (rewrite the tfdt in the first
media segment with a small python script you also commit under Tools/LeopardMSETests/), the page seeks to
buffered.start(0) right after the first appends and then plays. Assert: currentTime advances at real-time rate
(measure wall clock vs currentTime over >= 6 s, within +-15%), no stall > 1 s, getVideoPlaybackQuality (or
webkitDecodedFrameCount/webkitDroppedFrameCount) shows no excess frames. Use the existing 87/88/89 pages as templates.

## Hard constraints (YouTube must never regress)
Must stay PASS 3x each at the end: 85, 86, 87, 88, 89 (media/YouTube-shaped), plus all other mainline pages,
tests/offline/run-offline.sh <worktree> and tests/offline/run-pacing-test.sh <worktree>. List every shared line changed.
10.6 toolchain: no std::optional/variant, no C++20, FFmpeg 4.x API only.

## Writable area
Source/WebCore/platform/graphics/ffmpeg/**, Source/WebCore/Modules/mediasource/SourceBuffer.{h,cpp} only if unavoidable
(say why), Tools/LeopardMSETests/, and the gate-page exception above. Nothing else; anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 96 --no-build
    ../../../tests/offline/run-offline.sh .
    ../../../tests/offline/run-pacing-test.sh .
Never run ./build_610.sh yourself. No ssh. Commit with explicit paths only (never git add -A). Do not commit in the
root repo; the supervisor commits your gate page and media.

## Report
Root cause found (with log evidence from your test), fix, shared lines changed, gate output (85-89 and 96 three runs
each), limits, MANUAL items.
