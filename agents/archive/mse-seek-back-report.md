Everything is committed (only scratch files untracked). Final report follows.

FINAL REPORT

## mse-seek-back — MSE seeks into already-buffered data now play (gate 88 PASS 3×, no regressions)

### Root cause (as found in code)
`MediaPlayerPrivateFFmpeg::seek()` never called `m_mediaSourceClient->seekToTime(time)`. That is the path (→ `MediaSourcePrivateClient::seekToTime` → `SourceBuffer::seekToTime`, synchronous on the main thread → `SourceBuffer::reenqueueMediaForTime` per track) by which real WebKit re-feeds a seek target from its track buffers: it walks back to the sync sample at/before the target, calls `SourceBufferPrivate::flush(trackID)`, fills `decodeQueue` with non-displaying copies (sync sample → target) followed by every sample to the end of the track buffer, and then `provideMediaData` → `enqueueSample(sample, trackID)` while `isReadyForMoreSamples()`. In our backend that whole path was dead: `SourceBufferPrivateFFmpeg::isReadyForMoreSamples()` was unconditionally `false` (decoding is push-from-demuxer), so after a flush nothing was ever pushed. For a seek into UNBUFFERED data that was fine (the page appends the target segments, gate 87 / 0974b592a6), but for a seek into data `SourceBuffer.buffered` already covers (YouTube never re-appends), nothing was demuxed or decoded → clock stuck at the target, readyState 3 forever. `MediaSampleFFmpeg` already keeps the coded packet (`codedBytes/codedByteCount/presentationTime/isSync`; `createNonDisplayingCopy` keeps bytes and type, only creator is `FFmpegDemuxer.cpp`), so design A was viable without touching WebCore.

### Design chosen: A — replay WebCore's track-buffer samples into the existing demuxer FIFOs
Mirrors `MediaPlayerPrivateGStreamer::seek()`, which also calls `m_mediaSourceClient->seekToTime(time)`. Reused: the demuxer's live packet FIFOs, seek flushes, pump pacing (`videoPumpDecision`), clock and present path — no new decode path. Rejected B (ring re-open): ring compaction, non-contiguous timelines and fMP4 make it fragile and it needs a second demuxer index. Works for both WebM (VP9/Opus) and fMP4 (H.264/AAC) because it is container-agnostic: it replays the packets the demuxer already emitted.

### Files / functions (all inside the writable area; commits `5dfbc3fa28`, `07ea4845d7`, `c2509705ec`)
- `Source/WebCore/platform/graphics/ffmpeg/FFmpegDemuxer.{cpp,h}` — new `requeueCodedSample(sample, trackID, targetSec)` parks a coded track-buffer sample in the live per-track FIFO (marked `replayed`; refuses pts < target−0.05, and refuses a replay older than an already-parked live packet so ordering stays monotonic), `dropReplayedPackets(videoOnly, audioOnly)`, `hasReplayedPackets()`, `replayedSampleCount()`. Lock order `m_decoderLock → m_videoQueueLock` matches the existing flushes. FIFO-full → refused (logged).
- `Source/WebCore/platform/graphics/ffmpeg/MediaPlayerPrivateFFmpeg.{cpp,h}` — `isReplayActive()` / `replayTargetSec()` (atomics `m_replayActive` / `m_replayTargetUsec`, cleared by both `load()` paths). `seek()`: **after** the existing audio/video flushes (so packets parked by the synchronous `seekToTime` survive), if MSE client && !progressive && `buffered()` contains the target → set target, `m_replayActive=true`, log `[FFmpeg MSE seek-back] ... inside buffered`, call `m_mediaSourceClient->seekToTime(time)`. Otherwise close replay and `dropReplayedPackets()` on the pacing demuxers (unchanged behaviour for unbuffered seeks / progressive).
- `Source/WebCore/platform/graphics/ffmpeg/SourceBufferPrivateFFmpeg.cpp` — `isReadyForMoreSamples` is `true` iff replay active and no live sample seen yet for that track; `enqueueSample` replay branch → `requeueCodedSample` (log `enqueueSample[N] track pts sync -> parked/refused`); `notifyClientWhenReadyForMoreSamples` + replay → 20 ms one-shot `Timer` → `sourceBufferPrivateDidBecomeReadyForMoreSamples` (skips while seeking, no spin); `flush(trackID)` → `dropReplayedPackets(video/audio)` + `liveSeen=false`; `deliverPendingHandoff` notes the first live sample per track → replay ends for that track (seamless push-mode resume, live output is dropped only if it is *older* than the replay tail — a discontinuity, as before). Timer stopped in dtor / `removedFromMediaSource`.
- `Tools/LeopardMSETests/89-mse-seek-back-buffered-mp4.html` + `README.md` + `media/seek-mp4/` (v-init/a-init + v-01..10/a-01..10, 2.0 s DASH segments, IDR every 2 s, avc1.42C01F + mp4a.40.2 AAC-LC 44.1 kHz stereo, 1.7 MB). Same shape as 88: append 0–4 s, play, seek 13 s (append 12–16), then back to 1 s with no re-append; asserts the clock advances past 1.3 s. `node --check` passes.

### Shared (normal-playback-reachable) lines changed
1. `seek()` MSE branch: new replay block runs **only** when `buffered()` contains the target; the else-branch is the old behaviour plus `dropReplayedPackets()` (no-op when nothing was parked). Unbuffered-seek path (87) is unchanged.
2. `isReadyForMoreSamples`: still `false` whenever replay is inactive (i.e. today's behaviour).
3. `enqueueSample`: new branch only when `isReplayActive()`; otherwise identical.
4. `flush(trackID)`: adds `dropReplayedPackets` (no-op in normal playback) and `liveSeen=false`.
Pump/clock/buffered-clamp/audio-gate code untouched.

### Memory cost
None new: coded bytes were already kept by `MediaSampleFFmpeg` in WebCore's track buffers. Replay parks copies of those packets in the FIFOs only while a replay is active (bounded by the existing FIFO caps: audio 4 MB, video 256 MB; overflow is refused and logged), and they are dropped on the next seek/flush.

### Gate output (all on my build dir `build-610-mse-seek-back`, 1788/1788 objects, 0 errors)
- `--suite all`: **28/28 passed**, incl. 85-progressive-webm, 86, 87, 88.
- `--suite js --only N --no-build` × 3 each: 88 PASS, 87 PASS, 86 PASS → **9/9**.
- `run-offline.sh`: 3 passed, 0 failed (audio golden diff 0).
- `run-pacing-test.sh`: PASS: 0 failures.

### Limits
- Ring compaction / `remove()` eviction are irrelevant to design A (it never re-reads the ring), but a target whose samples are no longer in the *track buffers* (evicted by WebCore's own `remove()`) falls back to today's behaviour (needs re-append).
- If the replayed audio exceeds the 4 MB audio FIFO cap, the remainder is refused; the live demuxer output takes over once it catches up.
- Replay into a buffered region whose sync sample is not an IDR is handled by WebCore's track buffer (it starts at the previous sync sample, as mandated).

### MANUAL items (outside my writable area)
1. Add gate 89 to the test list: copy `Tools/LeopardMSETests/89-mse-seek-back-buffered-mp4.html` → `tests/offline/webcore/js/`, `Tools/LeopardMSETests/media/seek-mp4/` → `tests/offline/webcore/js/media/seek-mp4/` (same relative `media/seek-mp4/...` paths the page uses).
2. Optional: on the 10.6 machine, verify YouTube seek-back manually; the console log should show `[FFmpeg MSE seek-back]` followed by `enqueueSample[...] -> parked` and then `live` hand-off lines.
