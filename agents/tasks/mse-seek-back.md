# Task: mse-seek-back - MSE seeks into already-buffered data must play (YouTube seeking)

## Why
The FFmpeg MSE backend decodes straight from its own demuxer, which is fed only by appendBuffer() bytes. On a seek,
MediaPlayerPrivateFFmpeg::seek() flushes every decoder/FIFO and assumes "audio/video for the new position arrives from
the re-appended segments". That holds for a seek into UNBUFFERED data (the page appends the target segments; gate 87,
fixed on mainline in 0974b592a6). It fails for a seek into data that is ALREADY buffered: YouTube does not re-append
what SourceBuffer.buffered already covers, so nothing is ever demuxed or decoded for the target, the clock sits at the
target and playback never resumes. On the 10.6 Mac Pro: gate 88 seeks to 13 s (appends 12-16 s), then back to 1 s
(buffered 0-4 s) and stays at t=1.00 readyState=3 forever; the log after "resetForSeek pts=1.000" shows only flushes
and "AVIO-WAIT ... no data" (the demuxer ring was fully consumed). The user sees this on YouTube when seeking back,
or forward within the buffered-ahead window.

WebCore already does the right thing at its level: SourceBuffer::seekToTime -> reenqueueMediaForTime() picks the
samples from the track buffers (from the sync sample at or before the target) and calls
SourceBufferPrivate::flush()/enqueueSample()/... for each track. Find out what SourceBufferPrivateFFmpeg does with
those calls today (likely ignores them because decoding is push-from-demuxer) and what the samples carry
(MediaSampleFFmpeg: does it keep the coded packet bytes? if not, it must, or the backend must keep its own index).

## Suggested designs (pick one, justify it in the report)
A. Replay from WebCore's track buffers: make MediaSampleFFmpeg keep the coded packet (it is tiny relative to the
   decoded frames; check memory) and, after a seek whose target is inside buffered, feed the re-enqueued samples
   (from reenqueueMediaForTime) into the existing decode path (the video/audio packet FIFOs of the demuxer, after the
   seek flush) until the live demuxer output catches up, then resume push mode. This mirrors real WebKit.
B. Replay from the demuxer ring: index every appended cluster (ring absolute byte offset -> cluster start timestamp;
   the "cluster-ts raw=... at byte N" detection exists) and, on a seek into buffered data, re-open the demuxer at the
   nearest cluster boundary <= target (with the stored init segment), dropping samples before the target. Must cope
   with the ring holding non-contiguous timelines (0-4 s then 12-16 s), compaction (bytes before m_absoluteBase are
   gone: fall back to design A or report), and both fMP4 (avc1/mp4a, YouTube's other format) and WebM.
Whatever you choose must work for BOTH containers YouTube uses: WebM (VP9/Opus) and fMP4 (H.264/AAC).

## Hard constraints (YouTube must never regress)
- Normal playback, forward seeks into unbuffered data and the existing pacing/clock/buffered-clamp/audio-gate logic
  must behave exactly as today. Take the new path only when the seek target is inside buffered and no append is
  pending for it. Prefer new code over edits to shared code; list every shared line you change.
- Gates that must stay PASS: 86 (YouTube-shaped whole-file VP9+Opus), 87 (forward seek, segment appends), 85
  (progressive WebM), all other mainline pages, tests/offline/run-offline.sh <worktree> and
  tests/offline/run-pacing-test.sh <worktree>.
- Add an fMP4 variant of 88 (89-mse-seek-back-buffered-mp4.html) using H.264+AAC DASH segments you generate with
  ffmpeg into tests/... NO: tests/ is root-repo and read-only for you. Instead put the page and media under
  Tools/LeopardMSETests/ in your worktree and describe them in the report; the supervisor will move them into the gate.
- 10.6 toolchain: no std::optional/variant (WTF::Optional/Variant), no C++20, FFmpeg 4.x API only.

## Writable area
Source/WebCore/platform/graphics/ffmpeg/**, Source/WebCore/Modules/mediasource/SourceBuffer.{h,cpp} and
Source/WebCore/platform/graphics/SourceBufferPrivate*.h only if unavoidable (say why), Tools/LeopardMSETests/ (new).
Never touch JavaScriptCore, css/style/rendering or WebKitLegacy.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all                     # build + deploy + all pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 88 --no-build # target
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 87 --no-build
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 86 --no-build
    ../../../tests/offline/run-offline.sh .
    ../../../tests/offline/run-pacing-test.sh .
Target: 88 PASS. At the end run 86, 87, 88 three times each; all nine must pass. Never run ./build_610.sh yourself.
No ssh: a crash shows as "no result / crash"; note it in the ledger and the supervisor pulls the log. Commit with
explicit paths only (never git add -A), one commit per logical step.

## Report
Root cause as found in code (what SourceBufferPrivateFFmpeg did with re-enqueued samples), design chosen and why,
files/functions changed, every shared (normal-playback-reachable) line changed, memory cost, gate output (3x runs),
the fMP4 test you built, limits (compaction, eviction via remove()), MANUAL items.
