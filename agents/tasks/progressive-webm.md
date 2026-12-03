# Task: progressive-webm - play plain (non-MSE) WebM URLs with the FFmpeg backend

## Why
610 on 10.6 has no media engine for ordinary media URLs. `MediaPlayerPrivateFFmpeg` exists only for Media Source
Extensions: `supportsType()` returns IsNotSupported when `!parameters.isMediaSource`, and `load(const String& url)` sets
NetworkState::FormatError. So `canPlayType()` returns "" for every type, and `<video src="x.webm">`, `<audio src>` and
`<source>` lists fail with MEDIA_ERR_SRC_NOT_SUPPORTED (`play()` rejects with NotSupportedError). Sites hit this
constantly (GitHub's landing-page hero video, news-site clips, audio players). YouTube works because it uses MSE.

The bundled 10.6 FFmpeg (dist/ffmpeg-4-x86_64) already has everything needed: matroska demuxer and the vp8, vp9, vorbis
and opus decoders. The MSE path already does decode, present (direct pipeline), audio (CoreAudio renderer + swresample)
and A/V pacing. Reuse all of it.

## Scope
IN: progressive playback of WebM (video/webm, audio/webm) with VP8/VP9 video and Vorbis/Opus audio, from http(s), file
and blob URLs, via `<video src>`, `<audio src>`, `<source>` selection and `el.src = ...`.
OUT: MP4/H.264/AAC progressive (keep `video/mp4` NOT supported for non-MSE, so `<source>` lists fall through to WebM;
an mp4 follow-up may come later), HLS, AV1, Matroska .mkv beyond what WebM needs, DRM.

## Suggested design (you may choose another if it is simpler and keeps MSE untouched)
- `supportsType()`: for `!isMediaSource`, return IsSupported/MayBeSupported for containers video/webm and audio/webm
  when the codecs are absent or all in {vp8, vp9, vp09.*, vorbis, opus}; IsNotSupported for everything else
  (including video/mp4, audio/mp4, application/octet-stream and av01). MSE answers must stay byte-for-byte as today.
- `getSupportedTypes()` may stay as is (it is the MSE list) or gain the plain webm types; do not drop any entry.
- `load(const String& url)`: create an internal MediaSourcePrivateFFmpeg + one SourceBufferPrivateFFmpeg (or an
  equivalent internal feeder) and stream the resource into it. Fetch bytes with WebCore's loader on the main thread
  (PlatformMediaResourceLoader from `m_player->createResourceLoader()`, as the GStreamer WebKitWebSource does; requestResource
  + PlatformMediaResourceClient::dataReceived), append chunks as they arrive, signal end of stream when loading finishes.
  The demuxer already copes with a whole WebM arriving in pieces (see the 86 log: EBML magic -> delegate-to-FFmpeg path).
- Report duration, natural size, readyState and networkState transitions the way HTMLMediaElement expects for a plain
  URL: loadedmetadata (duration + videoWidth/Height), loadeddata, canplay, canplaythrough, timeupdate, ended.
  Broken data -> MEDIA_ERR_SRC_NOT_SUPPORTED (4) or MEDIA_ERR_DECODE (3), never a hang.
- Seeking: support seek within already-downloaded data at least (currentTime = x after metadata). Range requests are
  optional; if you skip them, say so.
- Audio-only WebM (`<audio>`, or `<video>` with no video track) must play with the audio clock and no video pipeline.
- Memory: a 5 s test clip is tiny, but real sites serve 20-100 MB files. Do not hold the whole file twice; reuse the
  ring/eviction behaviour the MSE path already has or document the limit.

## Hard constraints (YouTube must never regress)
- The MSE path is shipping and tuned (pacing, buffered clamp, audio gate, eviction). Do not change MSE behaviour.
  Prefer new code paths/files that are taken only when there is no MediaSourcePrivateClient. If you must touch shared
  code, keep the MSE branch identical and say exactly what you changed in the report.
- 86-mse-webm-regression must keep passing (it is the YouTube-shaped guard: separate VP9 and Opus SourceBuffers,
  whole-file appends, endOfStream, play). Known quirk you must NOT "fix" in this task: in the FFmpeg backend
  SourceBuffer.buffered stays empty to JS (ranges are tracked internally) and append completion is reported before
  demuxing; YouTube copes with that today.
- tests/offline/run-offline.sh <your worktree> and tests/offline/run-pacing-test.sh must keep passing.
- 10.6 / 610 toolchain: no std::optional / value_or / std::variant / C++17 library features (use WTF::Optional, valueOr,
  WTF::Variant). No C++20. New .cpp/.mm files go in the right Sources/CMake list (look at how the existing ffmpeg files
  are listed). Frameworks link with -undefined dynamic_lookup, so the gate's "NEW UNRESOLVED C++ SYMBOLS" list must stay
  empty. FFmpeg API is 4.x (dist/ffmpeg-4-x86_64); do not use 5.x/6.x/7.x-only API.

## Writable area
Source/WebCore/platform/graphics/ffmpeg/ (all files; new files allowed), Source/WebCore/platform/graphics/MediaPlayer.cpp
(engine registration only, if needed), the CMake/Sources list that compiles the ffmpeg files. Read-only reference:
Source/WebCore/platform/graphics/gstreamer/WebKitWebSourceGStreamer.cpp (how 610 feeds a player from the WebCore loader),
Source/WebCore/html/HTMLMediaElement.cpp. NEVER touch Source/JavaScriptCore/, rendering/, css/, style/, or WebKitLegacy.
Anything else -> write it as MANUAL in the ledger.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all                          # build + deploy + all pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 85 --no-build      # target page
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 86 --no-build      # YouTube-path guard
    ../../../tests/offline/run-offline.sh .
    ../../../tests/offline/run-pacing-test.sh .
Target: 85-progressive-webm PASS (canPlayType for webm types; vp9+opus, vp8+vorbis and opus-audio play past 1 s with
correct duration and 320x240; `<source>` fallback skips the mp4 and picks the webm; broken.webm errors with code 4 or 3).
Must stay PASS: 86, every other js page that passes on mainline (50-77, 80, 91), css 10/11/20/30/40 + github-css.
Expected FAIL (other branches): 78 (style-perf), 90 (adblock).
Run 85 and 86 three times each at the end; all six must pass (flakiness is a failure).
Compile errors: `grep -E ' error: ' ../../../build-610-progressive-webm/gate-build.log | head`.
A crash ("no result / crash"): you cannot ssh; write it in the ledger and the supervisor pulls the crash log.
Do not edit tests or media. Never run ./build_610.sh yourself; the gate runs it. The first build is a full WebKit build.
Commit in logical steps: git add <explicit paths> && git commit -m "progressive-webm: <step>". Never `git add -A`.

## Report
Design chosen and why; files added/changed; exactly which shared (MSE-reachable) lines changed, if any; gate output for
85 and 86 (3 runs each), the full suite summary, run-offline and run-pacing results; what is not supported (range
requests, mp4, seeking limits) and MANUAL items.
