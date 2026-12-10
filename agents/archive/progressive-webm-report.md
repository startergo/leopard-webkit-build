FINAL REPORT

## Design chosen and why

Plain WebM URLs are played by feeding the **existing MSE demuxer/decode/present machinery** from a new, separate main-thread progressive loader — `FFmpegProgressiveLoad` — instead of routing through `MediaSourcePrivateFFmpeg`/`SourceBufferPrivateFFmpeg`. The MSE source-buffer classes are exactly what the 86 YouTube-shaped guard exercises (quirks included), so I kept them untouched and used a code path taken only when there is no `MediaSourcePrivateClient`. This mirrors how 610's `WebKitWebSourceGStreamer.cpp` feeds a player from WebCore's loader: a main-thread `PlatformMediaResourceLoader` (`m_player->createResourceLoader()`), `requestResource` + a `PlatformMediaResourceClient` whose `dataReceived` appends into the demuxer's byte ring, and end-of-stream signalled when the load finishes. The demuxer, decode loop, audio (CoreAudio + swresample), present pipeline and pacing are all reused unchanged.

## Files and functions (all committed on `ffmpeg/progressive-webm`, base `39f8db4b7a`)

**New: `FFmpegProgressiveLoad.{h,cpp}`** (in `FFmpeg.cmake`)
- `create(player, url)`, `start()` — creates the `PlatformMediaResourceLoader`, wires a fresh `FFmpegDemuxer` to the player's pumps/audio/present, starts a 50 ms metadata poll `Timer`.
- `responseReceived`, `dataReceived`, `loadFinished`, `loadFailed` (resource client). `loadFinished` → `markEOS` + `setEndOfStreamMarked(true)`.
- `metadataTimerFired` — once `metadataReady()`: reports duration, natural size, hasVideo; `NetworkState::Loaded`; `readyStateChanged(HaveMetadata)` then `HaveEnoughData` (drives loadedmetadata → loadeddata → canplay).
- `stop()`, `fail(reason, NetworkState)`, `loadedSeconds()`, `demuxedEndSeconds()`.

**`FFmpegDemuxer.{h,cpp}`** (additive): `metadataReady()`, `durationSecs()`, `naturalVideoSize()`, sticky `openFailed()`, non-const `ringBaseOffset()`, `requestProgressiveSeek(t) -> bool`, `progressiveSeekPending()`, `reopenFromStartForSeek()` (worker; drops packets before target).

**`MediaPlayerPrivateFFmpeg.{h,cpp}`**: friend declaration; `getSupportedTypes()` += `video/webm`, `audio/webm`; new `static supportsProgressiveType()`; `supportsType()` early return for non-MSE; `load(const String&)` builds the loader and the present pipeline (as MSE does) and sets `NetworkState::Loading`/`HaveNothing`; `cancelLoad()`/dtor stop the loader; `buffered()` early-return; `seek()` → `requestProgressiveSeek`.

**`MediaPlayer.cpp`: not touched** (no registration change needed).

## Shared (MSE-reachable) lines changed — exactly two
1. `supportsType()`: a single `if (!parameters.isMediaSource) return supportsProgressiveType(parameters);` as the first statement; **MSE code below is byte-identical**. `supportsProgressiveType`: container `video/webm`/`audio/webm`; codecs in {vp8, vp9, vorbis, opus} or `vp09.*` → IsSupported; everything else (`video/mp4`, `audio/mp4`, octet-stream, av01) → IsNotSupported. MSE answers unchanged.
2. `getSupportedTypes()`: two additions only; no entry dropped.

`SourceBufferPrivateFFmpeg`, `MediaSourcePrivateFFmpeg`, the pacing/audio-gate logic and the present pipelines were not modified.

## Error handling
HTTP ≥ 400 / transport failure → `NetworkError`; unparseable data → `FormatError`. Per `HTMLMediaElement.cpp 2057-2222`, before metadata both yield `MEDIA_ERR_SRC_NOT_SUPPORTED` (4) via `noneSupported()`; after metadata a mid-download transport failure becomes a fatal NetworkError (code 2) instead of falling through no branch (which would have hung). The element is notified via `m_player->networkStateChanged()`.

## Gate output (final commit `a6d9dd3f91`)
- `--suite all`: build clean (`grep -E ' error: '` → nothing), **23/25 PASS**. Only failures are the expected ones from other branches: 78-custom-props-perf, 90-adblock-network-cosmetic. PASS: 50, 55, 60, 61, 62, 70–77, 80, **85**, **86**, 91, css 10/11/20/30/40, github-css.
- `85-progressive-webm` ×3 (`--no-build`): PASS, PASS, PASS.
- `86-mse-webm-regression` ×3 (`--no-build`): PASS, PASS, PASS.
- `run-offline.sh`: 3 passed, 0 failed (FFmpegMalloc signatures, decode+convert golden, audio decode+PCM golden).
- `run-pacing-test.sh`: PASS, 0 failures.

## Not supported / limits
- No HTTP range requests: seeking is supported only **within already-downloaded data** and only while the ring hasn't been compacted (compaction kicks in once > 50 MB has been consumed; after that `requestProgressiveSeek` refuses and the seek is ignored). Seeking before metadata is ignored.
- MP4/H.264/AAC progressive, HLS, AV1, DRM: out of scope (`video/mp4` stays unsupported for non-MSE so `<source>` falls through to WebM).
- Memory: the demuxer ring holds the downloaded file once (no second copy, no download throttle); no explicit cap on a huge single-file download.
- Broken data errors with code 4 before metadata (or 3 for a decode failure) rather than hanging; verified by the 85 broken.webm assertion.

## MANUAL items
None — all changes are inside the writable area.

## Needs supervisor build/runtime verification
The gate built and ran the full browser, but the following real-world cases deserve a look on the 10.6 machine: a large (20–100 MB) real-site WebM (memory growth, post-50 MB seek refusal), `blob:` and `file:` URLs, audio-only WebM through `<audio>` (audio clock, no video pipeline), the `ended` event at the end of a normal-length clip, and a mid-download network cut after metadata (should fire `error` with code 2, not hang).
