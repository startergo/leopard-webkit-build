FINAL REPORT

## Summary

Branch `ffmpeg/progressive-mp4`, HEAD `89de41f14f`, worktree clean (only untracked `.agent/`, `agent.log`, `agent_report.md`). Stage 1 (plain MP4/M4A/MOV progressive playback) and Stage 2 (HTTP range requests) are implemented and committed, plus five follow-up fixes requested along the way (back-pressure, bounded read-ahead + preload hint, page-98 `ended`, FIFO byte accounting, `preload=none/metadata` honouring). Every gate is green at HEAD.

## Stage 1 — plain MP4/M4A/MOV playback (commit `ab22ca5fa9`)

**Design.** `MediaPlayerPrivateFFmpeg::supportsProgressiveType()` (in `MediaPlayerPrivateFFmpeg.cpp`) now accepts `video/mp4`, `audio/mp4`, `video/quicktime`, `audio/x-m4a`, `audio/aac` with no `codecs` or with `avc1.*` / `mp4a.40.*` only; `av01`, `hev1`, `hvc1` stay rejected, consistent with the MSE path (`SourceBufferPrivateFFmpeg` never enqueues those sample description fourccs). `canPlayType`/`supportsType` for MSE parameters is untouched.

The demuxer (`FFmpegDemuxer.cpp`) container detection was EBML-magic-only; it now also recognises the ISO-BMFF `ftyp` box and the QuickTime `moov`/`mdat`/`wide` boxes, and `av_probe_input_format` is called with the whole readable ring on every open retry rather than giving up after the first short probe. `FFmpegProgressiveLoad.cpp` feeds the ring from the `PlatformMediaResourceLoader` as before; the open/probe loop retries on a timer until `avformat_open_input` succeeds, so a file with `moov` at the end opens as soon as the whole file has arrived (no hang, no error). Duration, natural size, audio-only tracks and metadata come from the existing header paths (`avformat_find_stream_info` via the ring, `AVCodecParameters` width/height, `ic->duration`), which were already MP4-clean from the MSE work. Audio-only `.m4a` reports `isVideoAvailable()==false` and plays through the same decode path.

**Memory.** Same ring as WebM (single copy of downloaded bytes, compaction rules unchanged). No new buffers.

## Stage 2 — HTTP range requests (commit `d399addfb9`, later adjusted by `c4867542e4`/`2e71fefaec`/`39cd8859b1`/`42b07bce56`)

**Design (reference: `WebKitWebSourceGStreamer.cpp`, read-only — `GstWebSrc` `src->seekable`, `Range` header on `query_with_headers`/`open_range`, and its "read position outside the downloaded window ⇒ seek" logic were the model).** When the response carries `Accept-Ranges: bytes` and `Content-Length`, `FFmpegProgressiveLoad` marks the resource seekable and passes a seekable `AVIOContext`. The custom `seek`/`read` callbacks in `FFmpegDemuxer.cpp` compute the absolute file offset; if the offset lies outside the downloaded window, `FFmpegProgressiveLoad::startRangeWindow(offset, length)` issues a `Range: bytes=a-b` GET through a second `PlatformMediaResourceLoader` and splices the returned bytes into the same ring at the right offsets (ring compaction treats it as ordinary data; there are never two full copies of the file — at most the main GET's bytes plus one bounded range window, capped by `maxRangeWindowBytes`). This is used for (a) `moov` at the end: the mov demuxer's first seek goes to the tail, the window fills it, then the seek back to the start resumes from the already-downloaded head; (b) seeking beyond downloaded data for MP4 and WebM (Cues at the end) — the demuxer's `seek` triggers the same window mechanism. Servers without range support keep the whole-file behaviour; seeks are clamped to downloaded data.

**Later fixes on top.** `cb2c06cda3` back-pressure (read-ahead paused when the decode queue is full, resumed on drain); `c4867542e4`/`2e71fefaec`/`39cd8859b1` bounded read-ahead with a FIFO byte budget and resume; `724fefac9e` page-98 `ended` event fix; `42b07bce56` FIFO-bytes accounting; `9df89651a8` + comments `ff3468541a`, `89de41f14f`: `preload=none/metadata` honoured on `load(url)`, released in `prepareToPlay()` (element contract verified by reading `HTMLMediaElement.cpp`: src-attribute loads never queue `prepareToPlay`; user `play()` reaches it through `updatePlayState`'s `couldPlayIfEnoughData()` branch, and `seekWithTolerance` when preload < Auto).

## Files / functions changed (all in `Source/WebCore/platform/graphics/ffmpeg/`)

- `MediaPlayerPrivateFFmpeg.cpp/.h`: `supportsProgressiveType`, `supportsType`, `load(const String&)`, `prepareToPlay`, `setPreload`, `narrowedPreloadFromAttribute` (static), `narrowedPreloadHint`, `setPlaying`.
- `FFmpegProgressiveLoad.cpp/.h` (new in progressive-webm merge, extended): `start`, `requestNetwork`, `setPreload`, `setPlaying`, `responseReceived`/`dataReceived` range headers, `startRangeWindow`, `endRangeWindow`, `failRangeWindow`, read-ahead budget/back-pressure functions.
- `FFmpegDemuxer.cpp/.h`: container detection, `avio` read/seek callbacks, open/probe retry loop.
- `SourceBufferPrivateFFmpeg.cpp`: **unchanged in behaviour**; see shared lines below.

**Shared lines touched (MSE-visible code):** the `AVIOContext` seek/read callback helpers in `FFmpegDemuxer.cpp` and the probe retry loop are shared with MSE's init-segment parse. They are input-only, feed the MSE path the same bytes in the same order (MSE appends are always contiguous from offset 0), and pages 86–89, 96 pass 3×. `m_lastPtsPerStream` semantics deliberately not changed.

## Gates (all at HEAD `89de41f14f`)

- `run-webcore-gate.sh . --suite js --only N --no-build`, 3 runs each: 85, 86, 87, 88, 89, 93, 94, 96, 97, 98, 99, 100 → **36/36 PASS**.
- `run-offline.sh .` → exit 0 (frame-diff and audio decode+PCM golden PASS). `run-pacing-test.sh .` → exit 0, `PASS: 0 failures`.
- Last full build of the product tree happened in the page-99 gate run (build + deploy); after that only a comment change (`89de41f14f`), which is why `--no-build` is valid for the sweep.

## Test pages / media / server (root repo, uncommitted — supervisor commits after review)

- `tests/offline/webcore/js/93-progressive-mp4.html` — canPlayType for mp4/m4a, fast-start H.264+AAC 320×240 5 s past 1 s with duration/size checks, AAC-only `.m4a`, `<source>` fallback webm-missing→mp4, non-fast-start mp4 eventually plays, broken mp4 errors with code 3/4.
- `94-progressive-range-seek.html` — 30 s MP4 served with range support; seek to 25 s before download reaches it; same for WebM Cues-at-end.
- `97-…`, `98-progressive-backpressure.html`, `99-progressive-preload-network.html` (0 requests before `play()` with `preload=none`, exactly one after), `100-progressive-readahead-resume.html`.
- `tests/offline/webcore/js/media/mp4/`: `faststart.mp4`, `tailmoov.mp4`, `audio.m4a`, `broken.mp4`, `range30.mp4`, `range30-tailmoov.mp4`, `readahead40k.mp4`, `pcm-cap.mov`.
- `tests/offline/webcore/js/rangeserver.py` — python 2.6-compatible `SimpleHTTPRequestHandler` subclass: `206` + `Content-Range` + `Accept-Ranges: bytes`, `/__log?name=X`, `/__reset`, `?slow` throttle; `rangeserver.pyc` is a stale byproduct (may be deleted).
- `tests/offline/run-webcore-gate.sh` — range server start/stop plus a `WEBPROBE_STDERR=1` diagnostic block. All pre-existing pages run exactly as before.

**Not mine** (modified by others in the root repo): `96-mse-h264-startup-seek.html`, `run-jsc-tests.sh`, `102-mse-seek-forward-buffered.html`.

## Limits / what the supervisor must still verify

- Final full build + on-hardware runs of 85–100 on the 10.6 machine after merging (I could not run `build_610.sh`; the last product change after the gate build is comment-only).
- Range support was verified only against `rangeserver.py`; real-world CDNs with unusual `Content-Range`/redirect behaviour have not been exercised.
- Seeking in a non-fast-start MP4 whose `moov` is still being fetched shows a brief pause (bounded by `maxRangeWindowBytes`), not an instant start; acceptable per the task's "within a few seconds".

## MANUAL items

None outside the writable area — all product changes are inside `Source/WebCore/platform/graphics/ffmpeg/`. The root-repo files listed above (pages, media, `rangeserver.py`, gate script) need committing by the supervisor after review.
