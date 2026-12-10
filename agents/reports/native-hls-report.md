FINAL REPORT

## Round 2 — `master+audio rendition error: got 'code 4'` on 10.6 hardware

**Root cause (deterministic state bug, not a race).** `FFmpegHLSLoad::processPlaylist(bool isAudioRendition)` installed the EXT-X-MEDIA audio rendition playlist and called `scheduleNextFetch()` while `m_state` was still `State::FetchingAudioPlaylist`. The scheduler's first guard is `m_state != State::Idle → return`, so after the rendition playlist arrived **no segment request was ever issued** (neither audio nor video). The player then hit its no-data watchdog / ended path and fired `MEDIA_ERR_SRC_NOT_SUPPORTED`.

Secondary contributing issues fixed in the same commit:
- URL resolution used one shared base: the rendition playlist and its segments now resolve against their own playlist URL (`m_masterUrl` / `m_mediaBaseUrl` / `m_audioBaseUrl` are separate).
- `scheduleNextFetch()` set `m_state` before starting a segment request; a request that could not be started left the state stuck → now `if (!fetchSegment(..)) m_state = State::Idle;` (same for `fetchAudioSegment`).
- `startVariantSwitch()` did not clear rendition state (`m_hasAudioPlaylist`, `m_fedAudioInitUri`, `m_audioInitBytes`, `m_audioPlaylistPending`) → now reset, then re-derived from the new variant.

**Commit `50bc554e9b`** (staged by explicit path, only two files):
- `Source/WebCore/platform/graphics/ffmpeg/FFmpegHLSLoad.cpp` — `processPlaylist`, `startVariantSwitch`, `scheduleNextFetch`, URL-base helpers
- `Source/WebCore/platform/graphics/ffmpeg/FFmpegHLSLoad.h` — the three URL members

**Evidence from the 10.6 stderr log** (`[FFmpeg HLS]` lines, macmini): master 200 → `vo/vanilla.m3u8` 200 → `audio/vanilla.m3u8?name=hlsaudio` 200 → `audio/seg000.ts` → `vo/seg000.ts` → `vo/seg001.ts` → `audio/seg001.ts` … alternating through seg006; no `failed` lines except the intentional `playlist-as.mp4` → 404 → error 4 check.

## Gate results (macmini, HEAD 50bc554e9b, build clean — 0 `error:` in gate-build.log)

| Gate | Result |
|---|---|
| 101-native-hls | **PASS 5 runs in a row** (run 1 with build, runs 2–5 `--no-build`) |
| 85, 86, 87, 88, 89, 93, 97, 98 | **PASS** (required set) |
| 94-progressive-range-seek | FAIL in the full-suite run (`timeout: pending 1`, load-related) but **PASS 3/3 standalone** — flake, not a regression |
| 96-mse-h264-startup-seek | FAIL — known main flake (supervisor: ignore) |
| `--suite all` | `45/48 passed` |
| run-offline.sh | exit=0, `3 passed, 0 failed` |
| run-pacing-test.sh | exit=0, `PASS: 0 failures` |
| Host HLS parser unit test | `149 checks, 0 failures` |

## Not mine — needs supervisor attention
**103-webcrypto fails reproducibly** (`subtle got=undefined want=object`, all `crypto.subtle` digest calls throw TypeError), including standalone `--only 103`. It is not a media page and my branch differs from `sl-port-610-final` only in `platform/graphics/ffmpeg/` files (+ `platform/FFmpeg.cmake` adding the new sources), so this is a main / build-configuration issue (WebCrypto not enabled in that build), not a native-hls regression. The supervisor's own macmini main run was 45/49, consistent with this being pre-existing.

## Manual items
None. Everything is inside `Source/WebCore/platform/graphics/ffmpeg/` (the round-1 source-list addition to `platform/FFmpeg.cmake` was already merged in main).

## Still worth a look at runtime (cannot be verified from here)
The task page uses muxed TS renditions and a video-only + separate AAC rendition playlist; both now play. Not exercised on hardware: live (no ENDLIST) playlist reload, EXT-X-BYTERANGE, mid-playlist variant downshift on a slow decoder, and SAMPLE-AES/FairPlay skipping against real-world Apple event streams — those paths are covered by the parser unit test and code reading only.
