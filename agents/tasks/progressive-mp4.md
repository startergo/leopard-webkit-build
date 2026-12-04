# Task: progressive-mp4 - play plain (non-MSE) MP4/H.264/AAC URLs, then add HTTP range requests

## Why
Plain media URLs play through FFmpegProgressiveLoad (merged from ffmpeg/progressive-webm), but only WebM:
`MediaPlayerPrivateFFmpeg::supportsProgressiveType()` accepts video/webm and audio/webm only, so `<video src=x.mp4>`
and `<source type="video/mp4">` are reported unsupported (canPlayType "") and the page falls back or shows nothing.
Common on the web (GitHub's landing-page hero video, news clips, product pages). The 10.6 FFmpeg build
(dist/ffmpeg-4-x86_64) has the mov/mp4 demuxer and the h264 and aac decoders; the MSE path already decodes H.264/AAC
for YouTube (see gate 89). Read agents' archived reports first:
../../../agents/archive/progressive-webm-report.md and ../../../agents/archive/mse-seek-back-report.md.

## Stage 1 - MP4 with the index (moov) before the media data ("fast start")
- supportsProgressiveType(): accept video/mp4, audio/mp4, video/quicktime (and the codecs avc1.*, mp4a.40.*, and no
  codecs param). Keep rejecting av01/hev1/hvc1 (no realtime decode on the target Macs) - check what the MSE path
  decides for HEVC and stay consistent. MSE answers must not change.
- Make the progressive loader/demuxer path handle mp4: the demuxer's container detection (EBML magic today), opening
  avformat on a growing ring with the mov demuxer, duration/natural size/metadata, audio-only m4a.
- Index at the END of the file (non-fast-start): with stage 1 alone this must still play once the whole file has
  arrived (no hang, no error), just late. Make sure the open/probe does not give up on a partial ring.

## Stage 2 - HTTP range requests (only after stage 1 passes the gate; commit stage 1 first)
- When the server sends Accept-Ranges: bytes and Content-Length, let the demuxer's avio seek read outside the
  downloaded window by issuing a Range request through the same PlatformMediaResourceLoader and refilling the ring.
  Use it for: (a) moov at end -> fetch the tail first, then play from the start immediately; (b) seeking beyond the
  downloaded data, for both MP4 and WebM (WebM Cues at the end).
- Servers without range support keep today's behaviour (whole-file download; seek limited to downloaded data).
- Bound memory: do not keep two full copies; reuse the ring/compaction rules.
- The gate's local server on the 10.6 machine is python 2 SimpleHTTPServer, which ignores Range headers. EXCEPTION to
  the read-only rule: you may change ../../../tests/offline/run-webcore-gate.sh so the server it starts on the 10.6
  machine honours Range (a small python 2.6-compatible SimpleHTTPRequestHandler subclass returning 206 with
  Content-Range and Accept-Ranges: bytes). Every existing page must behave exactly as before.

## Test pages and media
EXCEPTION to the read-only rule: write these straight into the gate, ../../../tests/offline/webcore/js/93-*.html,
94-*.html and ../../../tests/offline/webcore/js/media/mp4/ (new files only; never edit existing pages or media).
- 93-progressive-mp4.html: canPlayType for video/mp4 avc1.42E01E,mp4a.40.2 and audio/mp4; play a fast-start H.264+AAC
  mp4 (320x240, ~5 s) past 1 s with correct duration and size; an AAC-only .m4a past 1 s; `<source>` list
  (webm missing -> mp4) picks the mp4; a non-fast-start mp4 eventually plays; a broken mp4 errors with code 3 or 4.
  Generate media with ffmpeg (libx264 baseline, -movflags +faststart for the fast-start file, without it for the other).
- 94-progressive-range-seek.html (stage 2): a 30 s file served with range support; seek to 25 s before it has
  downloaded; playback must resume within a few seconds. Same for WebM.

## Hard constraints (YouTube must never regress)
- MSE behaviour and code paths unchanged; every shared line you touch listed in the report.
- Must stay PASS: all mainline pages, especially 85 (progressive WebM), 86, 87, 88, 89 (MSE/YouTube-shaped),
  plus tests/offline/run-offline.sh <worktree> and tests/offline/run-pacing-test.sh <worktree>.
- 10.6 toolchain: no std::optional/variant (WTF::Optional/Variant), no C++20, FFmpeg 4.x API only.

## Writable area
Source/WebCore/platform/graphics/ffmpeg/**, the CMake list compiling those files, plus the two root-repo exceptions above.
Read-only: Source/WebCore/platform/graphics/gstreamer/WebKitWebSourceGStreamer.cpp (range-request reference),
HTMLMediaElement.cpp. Never touch JavaScriptCore, css/style/rendering, WebKitLegacy. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all                     # build + deploy + all pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 85 --no-build # and 86, 87, 88, 89
    ../../../tests/offline/run-offline.sh .
    ../../../tests/offline/run-pacing-test.sh .
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 93 --no-build # your targets (94 for stage 2)
Never run ./build_610.sh yourself. Do not git-commit in the root repo; the supervisor commits your test pages/media
and the gate-script change after review.
No ssh. Commit with explicit paths only (never git add -A), one commit per logical step, stage 1 before stage 2.

## Report
Per stage: design, files/functions, shared lines changed, memory behaviour, gate output (85-89 three runs each at the
end), the test pages/media/server you built and their expected results, limits, MANUAL items.
