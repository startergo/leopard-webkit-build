FINAL REPORT

## Root cause (with evidence from gate page 96)

The ESPN page seeks to `buffered.start(0)` (≈0.07 s) immediately after the first appends. In the FFmpeg backend this hit two interacting defects:

**1. The replay/live hand-over was PTS-based and fired far too early.** `MediaPlayerPrivateFFmpeg::seek` flushed the demuxer FIFOs (discarding packets *already parsed and parked for the target*), flushed the decoder and dropped decoded frames via `resetForSeek`. The seek-back replay (`SourceBufferPrivateFFmpeg::enqueueSample → FFmpegDemuxer::requeue*Packet`, main thread) then re-fed track-buffer samples while the live demuxer worker kept parking new packets. The old hand-over rule was "first live sample seen → replay off for that track". Since the worker was already parking packets *ahead* of the replay, the replay was cut off after 1–2 samples: either a **GAP** (pump waits for the next IDR → freeze) or **DUPLICATES** (replayed and live copies of the same samples decoded twice → the decoded frontier ran ahead of the clock → the reseat jumped the clock forward → "fast-forward").

**2. `requeueCodedSample` refused packets with `pts < target − 0.05`.** For a P/B target that is exactly the non-displaying IDR + reference copies WebCore sends first; the pump then sat in "awaiting keyframe" and discarded the whole replay.

Evidence: the ESPN system.log in the task (3 decoded frames dropped, 52 video packets flushed, replay "off for this track" after one live sample). Page 96 reproduces the shape (H.264 High, B-frames, negative first tfdt, separate video/audio SBs, seek to `buffered.start(0)` after first appends). Before the fix it showed a multi-second freeze after `seeked` followed by a burst; after the fix (DIAG run): `wall=6.19 media=6.11 rate=0.987 maxStall=0.08 decoded=184 dropped=0`, `seeked@0.000 playing@0.00`, `+1s decoded=54`, `+2s decoded=114` (steady 30 fps, no freeze, no duplicate frames).

## Fix (sequence-based, exact with B-frames where PTS comparison is ambiguous)

Every sample gets a monotonically increasing **sequence number** at creation on the demuxer worker (`std::atomic<uint64_t> s_sampleSequence` → `FFmpegDemuxer::nextSampleSequence`); `MediaSampleFFmpeg::sequence()` and `createNonDisplayingCopy` preserve it; every parked `Queued*Packet` carries it.

- `FFmpegDemuxer::flush{Audio,Video}Packets` records `m_*LastParkedSeq = max(old, highest seq dropped)`; `queue{Audio,Video}Packet` advances it for every admitted live packet.
- New `FFmpegDemuxer::openReplayWindow()`: `handoverSeq = lastParkedSeq + 1`, clamped down to the lowest live parked sequence. `closeReplayWindow()`, `replayOvertaken(trackID)`.
- `queueVideoPacket`: during an open window a live packet whose seq < hand-over (i.e. already replayed) is dropped as a duplicate; the audio side has the mirror check.
- `requeueVideoPacket`: the replay of a sample whose seq ≥ hand-over marks the track **overtaken** (replay stops for that track, live takes over exactly). A sample whose live copy was already parked (same seq) is refused. The old `target`-based pts refusal is gone.
- `MediaPlayerPrivateFFmpeg::seek`: flushes → `openReplayWindow()` → `seekToTime`; outside-buffered / non-MSE seeks → `closeReplayWindow()` + `dropReplayedPackets()`.
- Pump (`FFmpegDemuxer::pumpVideo` + the `presentFrames` lambda in `MediaPlayerPrivateFFmpeg.cpp`): frames with pts < boundary (= target sample pts, snapshot under `m_videoQueueLock`) are decoded but not presented; a replayed packet that becomes the queue head while the window is still open and nothing has been displayed waits instead of racing ahead; a replayed packet that hits the Drop branch is decoded anyway (counter `m_videoReplayStaleOverrides`, first 10 logged).
- `SourceBufferPrivateFFmpeg`: removed `m_replayLive*` / `noteLiveSampleForReplay` / `replayLiveFlag` / `replayHasLiveSample`; `isReadyForMoreSamples` uses `m_demuxer->replayOvertaken(trackID)`.

**Files / functions changed** (all inside `Source/WebCore/platform/graphics/ffmpeg/`, 6 files, +530/−101):
- `FFmpegDemuxer.{cpp,h}`: `nextSampleSequence`, `openReplayWindow`, `closeReplayWindow`, `replayOvertaken`, `dropReplayedPackets`, `queueAudioPacket`, `queueVideoPacket`, `flushAudioPackets`, `flushVideoPackets`, `requeueAudioPacket`, `requeueVideoPacket`, `pumpVideo`, `readFrameLoop`, `QueuedAudioPacket`/`QueuedVideoPacket::sequence`, new members `m_{audio,video}{LastParkedSeq,ReplayActive,LiveHandoverSeq,ReplayOvertaken}`, `m_videoReplayStaleOverrides`.
- `MediaPlayerPrivateFFmpeg.cpp`: `seek`, the presentFrames lambda (`m_videoQueueLock` boundary snapshot).
- `MediaSampleFFmpeg.h`: `sequence()`, `createNonDisplayingCopy` (coded copy preserves `m_sequence`), new `m_sequence` member.
- `SourceBufferPrivateFFmpeg.{cpp,h}`: `enqueueSample`, `deliverPendingHandoff`, `notifyClientWhenReadyForMoreSamples`, `flush`, removed the PTS/live-flag hand-over members.
- FFmpeg APIs: no new libav* calls (packet/sample plumbing only); 10.6-safe C++ (no `std::optional`/`variant`).

## Shared lines changed (YouTube-sensitive paths)
`seek()` in `MediaPlayerPrivateFFmpeg.cpp` (window open/close around the existing flush sequence; non-MSE and out-of-buffer seeks close the window and drop replayed packets so the progressive path is unchanged), `pumpVideo` and the `presentFrames` lambda (the per-frame pts < boundary filter is the only present-path change; **pacing/reseat untouched** — `run-pacing-test.sh` passes). Verified by 85–89 passing 3×.

## Test assets (committed)
`Tools/LeopardMSETests/96-mse-h264-startup-seek.html`, `make_h264bf_media.sh` (libx264 High `-bf 3 -g 60`, AAC 48 kHz, 2 s DASH segments, separate init/segments per track), `rewrite_tfdt.py` (rewrites the first video segment's tfdt to a small negative value), `media/h264bf/` (17 files). The page copy at `tests/offline/webcore/js/96-…` and the 16 served media files under `tests/offline/webcore/js/media/h264bf/` are byte-identical to the worktree copies — **the supervisor commits those gate copies** (I did not commit in the root repo).

## Gate output
- `run-webcore-gate.sh . --suite all` (code v4, full rebuild, 0 build errors): **96 PASS**, 85 86 87 88 89 PASS → TOTAL 29/37.
- 96 **3×**: run #4 + `g96_2` + `g96_3` → PASS 3/3.
- 85–89 **3× each**: run #4 + `g85_2.log` + `g85_3.log` (`--only "8[5-9]"`) → `5/5 passed` both.
- `run-offline.sh .`: **3 passed, 0 failed**. `run-pacing-test.sh .`: **PASS: 0 failures**.
- Pre-existing, unrelated FAILs in the `--suite all` run (not media paths I touched; please compare against mainline before blaming this branch): 79-woff-fonts, 93-progressive-mp4 (crash), 94/97/98 progressive mp4 (`canPlayType('mp4')` false — looks like the gate build has no H.264/AAC decoder registered), 95-hsts, 50-aspect-ratio (crash).

## Commits (branch `ffmpeg/mse-espn`, not pushed, not merged)
- `1b704d96f3` mse-espn: exact seek-back replay hand-over by sample sequence; keep parked data on in-range seeks
- `2d1d06b9e9` mse-espn: add gate page 96 … with media generator, negative-tfdt rewriter and h264bf media
(Stale `index.lock` from a killed `git status` in this worktree's git dir had to be removed before committing; no other branch/worktree touched. `SourceBuffer.{h,cpp}` untouched.)

## MANUAL items
None.

## Limits / needs supervisor verification on the 10.6 machine
- The real ESPN clip (HLS fMP4, 2 s fragments, seek to 0.068 s) and YouTube could only be approximated by page 96 offline; the on-device run is yours. Watch the log for `VIDEO flush(seek)` followed by `replay` lines and confirm no freeze/burst after `seeked`.
- The gate is a host build of the ffmpeg backend only; the full `build_610.sh` compile and the 10.6 runtime (CoreAudio/CVDisplayLink timing) are unverified by me.
