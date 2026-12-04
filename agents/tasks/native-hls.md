# Task: native-hls - play HLS (.m3u8) given to <video src> natively, as Safari does

## Evidence (2026-12-04, https://www.apple.com/apple-events/ on the 10.6 Mac Pro, Safari 5 + our WebKit)
- The page sets video.src = https://events-delivery.apple.com/.../m3u8/vod_main_*.m3u8 directly (Safari UA => native HLS
  expected; no hls.js). canPlayType("application/vnd.apple.mpegurl") === "" but the progressive FFmpeg loader still
  takes the URL: system.log "[FFmpeg progressive] load(url=...m3u8)", 46 KB of PLAYLIST TEXT fed to the demuxer,
  packetCount=0, yet readyState=4, paused=false, currentTime creeps 0 -> 2.00, duration NaN, videoWidth 0 => black box.
- Same shape on many news/video sites that hand Safari an .m3u8.

## Goal
1. Correctness first: the progressive path must never report HAVE_ENOUGH_DATA / advance currentTime with no decodable
   stream. A URL/response that is an HLS playlist (Content-Type application/vnd.apple.mpegurl / audio/mpegurl /
   application/x-mpegURL, or body starting with "#EXTM3U") goes to the HLS path below; anything that cannot be opened
   ends in MEDIA_ERR_SRC_NOT_SUPPORTED (code 4).
2. Native HLS on top of the existing FFmpeg pipeline (no network in FFmpeg: all fetching through WebCore's
   PlatformMediaResourceLoader like FFmpegProgressiveLoad):
   - Parse master playlists (EXT-X-STREAM-INF with BANDWIDTH/CODECS/RESOLUTION, EXT-X-MEDIA audio groups) and media
     playlists (EXTINF, EXT-X-MAP, EXT-X-BYTERANGE, EXT-X-TARGETDURATION, EXT-X-MEDIA-SEQUENCE, EXT-X-ENDLIST,
     EXT-X-DISCONTINUITY, EXT-X-KEY METHOD=NONE / AES-128 (CBC, IV from tag or sequence number) — SAMPLE-AES and
     FairPlay -> unsupported, skip variant).
   - Pick a variant we can decode in real time on the target Macs: H.264 (avc1) + AAC (mp4a.40.x); never HEVC/AV1/
     Dolby; cap at 1080p (prefer <= 720p when the measured decode rate is too slow — simple, but no flapping).
     Separate audio renditions (EXT-X-MEDIA TYPE=AUDIO GROUP-ID) must be played together with the video.
   - Feed segments in order into the demuxer as one continuous stream: MPEG-TS segments concatenate; fMP4 = EXT-X-MAP
     init segment once + media segments (re-send init on discontinuity / variant switch, reopening the demuxer as the
     MSE path does for init-segment changes). Bounded read-ahead (~20-30 s), duration from the playlist (VOD: sum of
     EXTINF; live: Infinity + seekable window), seeking = pick the segment containing the target, flush, feed from there
     (reuse requestProgressiveSeek-style plumbing), live playlists reloaded every target-duration.
   - canPlayType("application/vnd.apple.mpegurl") and ("audio/mpegurl") return "maybe" once this works.
3. Do not touch MSE behaviour; progressive MP4/WebM behaviour unchanged.

## Base
Start from sl-port-610-final AFTER the progressive-mp4 back-pressure work is merged (the supervisor will tell you in your
inbox; if it is not yet merged, merge ffmpeg/progressive-mp4 into your branch first and keep up with it).

## Tests (EXCEPTION to the read-only rule: write NEW files straight into the gate)
../../../tests/offline/webcore/js/101-native-hls.html + media under js/media/hls/ (generate with ffmpeg: H.264+AAC, 30 s,
4 s segments; one TS variant set, one fMP4 variant set with EXT-X-MAP, a master playlist with two variants + one HEVC
variant that must be skipped + a separate AAC audio rendition, an AES-128 encrypted variant with a key file): plays,
duration 30, videoWidth right, seek to 20 s resumes, A/V both advance, playlist text served as a progressive URL with a
.mp4 name ends in error code 4 (not readyState 4). Use rangeserver.py "?slow" where useful.

## Hard constraints
85-89 (YouTube/MSE), 93, 94, 97, 98 must stay PASS 3x; run-offline.sh and run-pacing-test.sh pass. 10.6 toolchain: no
std::optional/variant, no C++20, FFmpeg 4.x API only. AES-128 via CCCrypt (10.6 has it).

## Writable area
Source/WebCore/platform/graphics/ffmpeg/** (new files allowed; add them to the same source list the ffmpeg files use),
plus the gate-page exception above. Else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 101 --no-build
    ../../../tests/offline/run-offline.sh .
    ../../../tests/offline/run-pacing-test.sh .
Never run ./build_610.sh yourself. No ssh. Commit with explicit paths only. Do not commit in the root repo.

## Report
Design, files/functions, what HLS features are covered/not, gate output (3x media pages), limits, MANUAL items.
FINAL reply must start with `FINAL REPORT`.
