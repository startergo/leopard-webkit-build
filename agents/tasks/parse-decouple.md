# Task: parse-decouple — hand every parsed sample to WebCore immediately; decode video as a separate paced consumer

## Context (merged on your base branch; keep it working)

- display-link + audio-master forward re-seats (gate cases 1-8)
- buffered-range contract: every published clock is clamped to a snapshot of the PAGE-visible
  MediaSource::buffered() (clampClockToBuffered / publishEffectiveClock; gate cases 15-21)
- avioReadPacket overflow fix
- DIAG logging commit c7b8aa84d0 (SourceBuffer.cpp drop/buffered logs `[FFmpeg MSE DIAG]`, and a
  HANDOFF log in SourceBufferPrivateFFmpeg.cpp). Leave the SourceBuffer.cpp logs alone (outside your
  writable area); you may adapt the HANDOFF log.

## The bug (instrumented YouTube run on slmacpro)

With the buffered clamp deployed, YouTube plays ~3 s, then holds forever (buffer health 0).
- WebCore drops NOTHING: 0 append-window drops, 0 need-random-access drops, 0 discontinuities.
- We never hand WebCore the samples:
  - audio SourceBuffer: WebCore holds [0-6.23] = clock (1.23) + kDeferredWindowSeconds (5 s).
    34,057 parsed audio samples (out to 57 s) sit in SourceBufferPrivateFFmpeg::m_deferredSamples.
    The WebM append callback (SourceBufferPrivateFFmpeg.cpp, the `deferred` block just before
    `sourceBufferPrivateDidReceiveSample`, ~line 320-345) withholds any sample with
    pts > clock + 5 s; flushDeferredSamples() releases them only as the clock approaches.
  - video SourceBuffer: WebCore holds [0-3.23] (97 samples). In FFmpegDemuxer::readFrameLoop
    (~line 1240-1290) each video packet is: handed to WebCore via m_callback(sample) (line ~1250,
    then the deferral above), then decoded INLINE (avcodec_send_packet/receive_frame under
    m_decoderLock), then m_presentFrameCallback -> MediaPlayerPrivateFFmpeg::enqueueDecodedFrame,
    whose retry loop waits up to 500 ms per frame when pushFrame's +3 s cap rejects it. So parsing
    (and the WebCore hand-off) crawls just ahead of the clock; the video ring grows unconsumed.
  - the audio demuxer additionally pace-waits (FFmpegDemuxer.cpp ~line 1033, kPaceWindowSec=60,
    `pace-wait enter ... lastPts=63.4 clock=3.17`), which also stops parsing relative to the clock.
- Result: the page-visible buffered range follows the CLOCK instead of what was appended; the clock
  is (correctly) clamped to that range; nothing advances. Before the clamp existed, the clock ran
  past buffered, YouTube saw buffer health ~0 and re-appended endlessly (512 MB fed for 80 s).

Reference behaviour we are matching: Firefox Nightly on the same machine plays this video (h264ify,
avc1 720p60) with buffer health ~43 s, 11 dropped of 8,506 frames, decode ~0.37 core
(libmozavcodec software H.264 + libyuv I422ToARGB) — parse promptly, keep everything appended,
decode as a paced consumer.

## What to implement (writable area: Source/WebCore/platform/graphics/ffmpeg/ only)

1. **pacing_logic.h** (pure; the test declares `enum class VideoPumpDecision { Decode, Wait, Drop }`
   before including the header, so make the decision a template over the enum type D):
   - `bool shouldDeferSampleHandoff(double samplePts, double clockSec)` → always false.
   - `template<typename D> D videoPumpDecision(double headPts, double clockSec, unsigned queuedFrames,
     unsigned queueCap, double leadSec, double staleSec)`: Drop if headPts < clockSec - staleSec; Wait if
     headPts > clockSec + leadSec or queuedFrames >= queueCap; else Decode.
   Run the gate until 0 failures (cases 1-8, 15-27).

2. **No deferred hand-off.** In the WebM append callback, hand every sample to WebCore at once
   (use shouldDeferSampleHandoff so the rule is the tested one). Remove m_deferredSamples /
   flushDeferredSamples (or reduce flush to "release everything" and stop filling the queue). Check
   the "Gated resume (PowerFox NotifyDataArrived)" logic right after the hand-off still makes sense.
   The fMP4 path already delivers without deferral — keep both consistent. If per-sample
   callOnMainThread floods the main thread at YouTube append rates, batch samples per main-thread
   hop (and say so).

3. **Separate video parse from decode** (mirror the existing audio FIFO + pumpAudio design):
   - readFrameLoop: for video packets, after m_callback(sample), clone the packet into a video packet
     FIFO (struct like QueuedAudioPacket: AVPacket*, ptsSec, isKey, bytes) instead of decoding inline.
     Handle backward jumps (YouTube re-appends an earlier range without seek) the way the audio FIFO
     does (`queue: backward jump ... dropping parked packets`).
   - Decode on a separate consumer thread: add a video pump (e.g. a dedicated "ffmpeg-vdecode" thread
     per player, or per demuxer) — NOT the audio pump thread, so heavy video decode never starves audio.
     The pump asks a gate (player-side `videoPumpGate`, mirror of audioPumpGate) built on
     videoPumpDecision with clock = published effective clock, queuedFrames/queueCap = the present
     pipeline's decoded-queue size and cap, leadSec 2.0, staleSec 0.5.
   - **Reference frames:** a "Drop" must not break the decode reference chain. If the head is stale,
     skip forward to the next keyframe in the FIFO that is not stale (drop everything before it
     undecoded, then avcodec_flush_buffers), or, if no such keyframe is queued yet, decode the stale
     packets but do not present them. Never decode a P-frame whose references were dropped.
   - Keep all codec-context access under m_decoderLock (the existing UAF fix); the present callback
     stays outside the lock.
   - With the gate in place, enqueueDecodedFrame should rarely block; keep its retry as a safety net,
     on the video pump thread.

4. **Parsing must not wait on the clock.** Remove the audio/video pace-wait on kPaceWindowSec (it
   existed to stop runaway CPU when every parsed packet was decoded; parsing compressed data is cheap,
   decode is now gated). Replace it with a memory guard only: if a demuxer's compressed FIFO exceeds a
   byte cap (e.g. 256 MB), the parser waits for the pump to consume — an overflow guard, not pacing.

5. **Seek / reset / teardown:** seek() and resetPtsForSeek must flush the video FIFO and the video
   decoder (avcodec_flush_buffers) and wake the pump; teardown must stop/join the video pump before the
   decoder is freed (follow the audio pump's unregister/teardown ordering and lock order — document it).

6. Keep the drop/decoded/presented counters (videoPlaybackQualityMetrics) correct: packets dropped
   undecoded or decoded-but-not-presented count as dropped.

## Offline gate (you CAN run it; you canNOT build or run the browser)

    ../../../tests/offline/run-pacing-test.sh .
Fails to compile now (shouldDeferSampleHandoff / videoPumpDecision missing). Read the contract with
`cat ../../../tests/offline/pacing_logic_test.cpp`. All of cases 1-8 and 15-27 must pass.

## Report

Mechanism; exact file:line changes; the threading model (which thread parses, hands off, decodes,
presents) and lock order; how references survive a stale drop; how backward jumps and seeks flush the
FIFO and decoder; teardown ordering; what replaced the pace-wait and why memory stays bounded; the
gate output pasted; and what needs build/YouTube verification by the supervisor. Expected on YouTube:
video.buffered extends tens of seconds ahead of currentTime, Stats for nerds buffer health > 0,
currentTime advances continuously past 45 s with no MediaSource rebuild, the demuxer ring stays small
(no UNCONSUMED-ALARM growth), CPU in the same range as Nightly. Commit by explicit path. Do not finish
until the hand-off is immediate, video decode runs on its own gated consumer, and the gate shows 0
failures.
