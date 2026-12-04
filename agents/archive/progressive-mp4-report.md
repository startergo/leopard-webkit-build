FINAL REPORT

## Summary

Both stages of the task are implemented, committed on `ffmpeg/progressive-mp4` (7 commits on top of base `f8ec1c1901`), and verified on the 10.6 machine through the webcore gate. Plain `<video src="x.mp4">` / `.m4a` / QuickTime URLs now play through `FFmpegProgressiveLoad`, and with a range-supporting server the demuxer's avio seek can read outside the downloaded window (moov-at-end, seek beyond buffered data, for MP4 and WebM alike). MSE pages 85–89 are unchanged in behaviour (3/3 each), 93 is 5/5, 94 passes, offline and pacing gates pass.

Only files inside `Source/WebCore/platform/graphics/ffmpeg/` were edited in the WebKit tree. The root-repo exception items (test pages, media, rangeserver.py, one line in the gate script) are written but **uncommitted** for the supervisor to review and commit.

## Stage 1 — MP4 with the index up front ("fast start")

**Design.** `supportsProgressiveType()` and `getSupportedTypes()` now accept `video/mp4`, `audio/mp4`, `video/quicktime` with no `codecs` param or with `avc1.*`, `avc3.*`, `mp4a.40.*` (HEVC `hev1`/`hvc1`, `av01` and unknown codecs still rejected — consistent with the MSE path, which has no realtime decoders for those on the target Macs). MSE answers are untouched: `supportsType()` still routes to the MSE-specific logic first.

The container detection in `FFmpegDemuxer::open()` was EBML-only; it now recognises the ISO-BMFF `ftyp` box as a progressive container and lets `avformat_open_input` probe a growing ring. Crucially, the open is a **retry loop** (`readFrameLoop`): with a partial ring, `avformat_open_input` can return `AVERROR_INVALIDDATA` while the `moov` is still arriving, so the worker waits for more bytes and retries rather than failing. Commit `34758cda73` fixed a race in that loop (the "open failed" and "bytes arrived" conditions could be missed) which had made the non-fast-start file fail intermittently with `FormatError` → `play()` rejected with `NotSupportedError`. With moov at the end, the file plays once the whole file is in the ring — late, but no hang and no error.

Duration / natural size / metadata come from the format context after a successful open, same as WebM; audio-only `.m4a` works because there is no video decoder to open and the audio path is container-agnostic.

## Stage 2 — HTTP range requests

**Design** (`4f34480356`, `aee7ba7d57`, `eac0c73c77`, `7cab6ecf80`, `988d6c3013`). Reference: `WebKitWebSourceGStreamer.cpp` (read-only) — it issues `Range: bytes=N-` through `ResourceHandle` when seeking outside the downloaded window and feeds the demuxer via appsrc; I adapted the approach to our avio ring rather than copying it.

- `FFmpegDemuxer` gained `setProgressiveSourceSize(uint64_t, bool rangeOk)`, `rangeMode()`, `setRangeRequestHandler(std::function<void(uint64_t)>)`, `beginRangeWindow` / `endRangeWindow` / `failRangeWindow` / `disableRangeMode`, `moveRangeWindowTo`, `ringEndOffset()`, `openVideoDecoder()`, `seekInPlaceForProgressive()`, and a `kRangeWindowWaitMs = 10000` bounded wait.
- `avioSeek` (`SEEK_SET` beyond the ring, `SEEK_END`, `AVSEEK_SIZE`) is where the range mode matters: outside the downloaded window it invokes the handler, parks the worker on a condition until the window is refilled (or the wait expires / load fails → graceful fallback to whole-file behaviour), then returns the offset. `AVSEEK_SIZE` in range mode returns the known `Content-Length` so the mov demuxer can compute `moov` at the end.
- `FFmpegProgressiveLoad`: on `responseReceived`, a `206` continues the range window; `>=400` fails it; anything else falls back to whole-file load. `len > 0 && Accept-Ranges == "bytes"` → `setProgressiveSourceSize(len, true)`. `loadFinished` reaching the total marks EOS, otherwise `endRangeWindow()`; `loadFailed` → `failRangeWindow()`. Static `startRangeLoad(const WeakPtr<FFmpegProgressiveLoad>&, uint64_t)` is the handler; it captures `weakThis`, and `stop()` uninstalls the handler first so a dying loader can't be called back.
- Seek: `requestProgressiveSeek` → in range mode `seekInPlaceForProgressive`, else `reopenFromStartForSeek` (the pre-existing WebM path, unchanged). After EOF the worker now parks instead of exiting so a seek is not lost (`eac0c73c77`). Pre-target video is dropped but the keyframe is kept (`queueVideoPacket`, gated on `m_progressiveDropBeforeSecs >= 0`, which is `-1` for MSE).
- The 94 fix (`988d6c3013`): `pacing_logic.h` clamps the wall clock to `m_maxDecodedPts` when ≥ 0, and nothing on progressive loads re-raised that frontier after a seek, so the clock was pinned at the 25.00 target forever. New `MediaPlayerPrivateFFmpeg::feedProgressiveDecodedFrontier(double)` (declared in the header after `setMaxDecodedPts`, defined after `pushClockToPacingDemuxers`, called from `publishEffectiveClock`) walks `m_pacingDemuxers` under `m_pacingDemuxersLock`, **skips non-progressive demuxers** (MSE skipped), reads `lastDecodedPtsSeconds` under `m_ptsLock` (not `streamCount()` — that reads worker-owned `m_fmt` unlocked, and this runs on the display-link thread), caps at clock+30 s, and raises `setMaxDecodedPts` monotonically. Mirrors `SourceBufferPrivateFFmpeg::updateWebmBufferedFromDemuxer`.

**Memory.** One ring only; a range window *moves* the existing window (`moveRangeWindowTo`) and the pre-existing compaction rules apply — no second buffer or full copy is kept. Rejected alternative: a second ring / full-file copy. `markEOS` for a non-final window was wrong (it would end the stream mid-file); `endRangeWindow()` is used instead.

## Shared lines touched (all in the writable area; MSE gating noted)

- `FFmpegDemuxer.cpp`: `pushBytes`, `avioSeek` (×6 hunks), `open()` (×2), `requestProgressiveSeek` (×2), `reopenFromStartForSeek`, `readFrameLoop` (×3), `queuedAudioBytes`, `queueVideoPacket` (×2). Every new branch requires `m_progressiveMode` (set **only** by `FFmpegProgressiveLoad::start`, atomic) and the range branches additionally require `rangeMode()`; the keyframe-keep is gated on `m_progressiveDropBeforeSecs >= 0` (−1 on MSE).
- `MediaPlayerPrivateFFmpeg.cpp`: `getSupportedTypes` (×3), `supportsProgressiveType` (×2), `pushClockToPacingDemuxers`, `publishEffectiveClock`. `feedProgressiveDecodedFrontier` skips non-progressive demuxers.
- Headers: `FFmpegDemuxer.h` (+88), `FFmpegProgressiveLoad.h` (+26/−), `MediaPlayerPrivateFFmpeg.h` (+9).

Gate evidence that MSE did not change: 86, 87, 88, 89 (MSE/YouTube-shaped) 3/3 PASS each.

## Gate output (deployed build of `988d6c3013`, `--no-build`)

- `--only 94`: PASS `94-progressive-range-seek` (seek to 25 s before download, MP4 + WebM) — 2/2 at the time (incl. the now-deleted diag page).
- `--only 93` ×5: `PASS 93-progressive-mp4` 5/5.
- `--only 8` ×3 (matches 78, 80, 85, 86, 87, 88, 89): all PASS, 3/3 each — `85-progressive-webm`, `86-mse-webm-regression`, `87-mse-seek-unbuffered`, `88-mse-seek-back-buffered`, `89-mse-seek-…`.
- `run-offline.sh .`: 3/3 PASS (decode+libyuv vs golden, 320x240 ×16 frames exact).
- `run-pacing-test.sh .`: 0 failures.
- Earlier full `--suite all` (at `aee7ba7d57`): 30/33 PASS; failures were 94 (since fixed) and `95-hsts` / `96-mse-h264-startup-seek`, which belong to other agents.

## Test assets and server (ROOT repo, untracked — supervisor commits)

- `tests/offline/webcore/js/93-progressive-mp4.html` — canPlayType for `video/mp4; codecs="avc1.42E01E,mp4a.40.2"` and `audio/mp4`; fast-start H.264+AAC MP4 (320x240, 5 s) past 1 s with duration ≈ 5 and 320x240; AAC-only `.m4a` past 1 s; `<source>` list (missing webm → mp4) picks the mp4; non-fast-start mp4 eventually plays; broken mp4 errors with code 3 or 4. Expected: PASS (observed 5/5).
- `js/media/mp4/`: `faststart.mp4` (197,204 B, moov@32), `tailmoov.mp4` (moov@192,623), `audio.m4a` (33,776 B, 4 s), `range30.mp4` (1,021,150 B, 30 s, faststart, keyframes every 1 s), `broken.mp4`. `js/media/range30.webm` (905,773 B, VP8 320x240 + vorbis, 30.02 s, Cues last, keyframes every 5.12 s). Generated with ffmpeg (libx264 baseline, `-movflags +faststart` only for the fast-start files).
- `js/94-progressive-range-seek.html` — for mp4 and webm: `loadedmetadata` → duration ≈ 30, 320x240, `currentTime = 25`; pass on `timeupdate > 25.5` within 8 s; 18 s watchdog. Expected: PASS.
- `js/rangeserver.py` — py2.6 `SimpleHTTPRequestHandler` subclass: `end_headers` always adds `Accept-Ranges: bytes` (needed on 200s too for loader detection, and on HEAD); `do_GET` for `bytes=N-` / `N-M` on an existing file with N < size → 206 + `Content-Range` + `Content-Length` + slice, otherwise stock 200/404/HEAD/dir listing; `ThreadingTCPServer`. Verified on 10.6.
- `tests/offline/run-webcore-gate.sh` L75 (one line, modified): `python -m SimpleHTTPServer $PORT` → `python $REMOTE/js/rangeserver.py $PORT`. Every existing page behaved identically in the full-suite run.

## Limits / what the supervisor should still verify

- No HEVC/AV1: rejected by `supportsProgressiveType` on purpose (no realtime decode on the target Macs), consistent with MSE.
- Range mode engages only when the server sends both `Accept-Ranges: bytes` and a positive `Content-Length`. Without it, behaviour is the old whole-file download; a tail-moov file then plays only after the whole file arrives.
- I could not observe stderr on the 10.6 machine (gate redirects it); only `window.RESULT` per page. Worth a manual check of the browser log for `range window` wait/fallback messages when a real-world server (e.g. GitHub's CDN) drops a range request.
- Not covered by the gate: HTTPS range servers with redirects, and `Accept-Ranges` on a 200 response after a 302 — handled by code reading only (`responseReceived` checks the final response).
- 10.6 toolchain respected: no `std::optional`/`variant`, `WTF::Optional`/`Variant` style kept; FFmpeg 4.x API only (`avformat_open_input`, `avio_seek` callbacks, `AVSEEK_SIZE`); `Condition::waitFor(Lock&, Seconds)` signature per `Condition.h:114`.

## MANUAL items (outside my writable area — root repo; I did NOT commit)

1. `tests/offline/run-webcore-gate.sh` line 75: the single `python -m SimpleHTTPServer $PORT` → `python $REMOTE/js/rangeserver.py $PORT` change (already applied in the working tree, uncommitted).
2. Add `tests/offline/webcore/js/rangeserver.py`, `93-progressive-mp4.html`, `94-progressive-range-seek.html`, `js/media/mp4/*` and `js/media/range30.webm` to git in the root repo.
3. Note: `95-hsts` and `96-mse-h264-startup-seek` are other agents' pages; their failures are unrelated to this work.

Branch `ffmpeg/progressive-mp4` is clean (only `.agent/` and `agent.log` untracked), 7 commits, nothing pushed or merged.
