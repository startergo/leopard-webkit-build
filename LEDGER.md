# Leopard WebKit MSE investigation — residual ledger

Open defects and unexplained observations, dated. Strike items only when
explained, not a new model subsumes them.

## Active defects (root-cause known, fix in flight)

### D2. Video demuxer parse stall at stream-specific boundary (added 2026-08-06)
- With R3 fixed, the freeze was unmasked: the video demuxer parses up to
  ~25.920s (varies: 22.560 in some runs, 25.920 in others) and **stops
  emitting packets**, even though YouTube continues appending data.
- Observed in the post-R3 session: video demuxer pktCount=483 pinned,
  audio demuxer pktCount=152332 and growing (audio parses fine).
- Distinct from R3 (clock walking past bufferedEnd) — R3 was a symptom of
  D2. With R3 fixed, D2 is exposed as the actual wall.
- **Hypothesis 2 (parser-side stall) confirmed** by D2-instrumented run:
  ```
  VIDEO SB 0x14e2526c0:  pktCount=105  ring.size=325MB  readOff=622KB  unconsumed=324MB
  AUDIO SB 0x14e2525a0:  pktCount=480000+  ring drained
  ```
  YouTube IS feeding video (324MB unconsumed in ring). Parser advanced
  readOff to only 622KB and stopped requesting more bytes. pktCount pinned
  at ~105.
- **NOT residual #3.** No mid-stream EBML-DETECT events on the stalled SB
  (only the first init at absOffset=0). The banked init-segment-keyed
  parser reset (commit 39184d479b) does not apply here — different
  mechanism.
- **AVSEEK_SIZE returning ring extent is NOT the cause.** Per-instance
  call-count analysis (D3-D2 capture): all 6 demuxers called AVSEEK_SIZE
  exactly ONCE, at idx=0, readOff~33KB (open-probe position). Zero
  multi-call instances. No growing-target mid-stream. The proposed -1 fix
  would have addressed this only by accident; ring-extent return is a
  stable single value per instance, not pathological on its own.
- **NEW LEAD: mid-stream SEEK_SET pattern differs between demuxers.**
  ```
  stalled video demuxer 0x145e1cb40: 1 call (AVSEEK_SIZE at open). ZERO seeks after open.
  healthy audio demuxer 0x1355dd280: 2 calls (AVSEEK_SIZE at open + SEEK_SET mid-stream to pos 3306153)
  ```
  Audio demuxer's mid-stream SEEK_SET (likely for Cues or next-Cluster
  lookup) succeeds and lets parsing continue. Video demuxer doesn't even
  ATTEMPT a mid-stream seek. Hypothesis: matroskadec on the video stream
  has different expectations about Cluster structure (Cues absent? Cue
  points wrong?) and isn't reaching the seek code path at all.
- **Phase-tag diagnostic deployed** to confirm AVSEEK_SIZE calls happen
  during open() vs mid-stream. Already strong evidence (idx=0, probe-
  time readOff) but the explicit tag settles it in one run.
- **Boundary varies with the stream** (22.560 in some runs, 25.920 in
  others). Not a constant in code (grepped). Most likely a chunk/Cluster
  boundary in YouTube's WebM segment, with structure matroskadec cannot
  parse past without help.

### D3. Unbounded demuxer parse rate (added 2026-08-06)
- Audio demuxer observed parsing at ~7× real-time (PTS advanced 20s of
  media in 3s wall, pktCount went 330728 → 340228 in 3s = 3000 pkt/s).
  CPU at 149% sustained on a 2-core machine.
- `readFrameLoop` is a tight `while(m_running) { av_read_frame(...) }` —
  no pacing against currentTime. The demuxer pulls bytes from the ring as
  fast as YouTube feeds them and produces packets that nothing consumes
  (no audio renderer exists in this port).
- **Relationship to R5 (refuted):** R5 was suspected to be CPU-starvation
  of the present path by the parse loop. R5 measured at 24-30 fps in
  pre-wall window — present path is fine. So D3 is real but its impact is
  "wasted CPU" not "starved presentation." Still worth fixing for
  measurement hygiene: every number collected while D3 is active is
  confounded by the CPU burn.
- **Fix target:** pace the worker against currentTime + window. The
  constraint is that audio's buffered range feeds the R3 readyState
  intersection — can't simply stop demuxing audio. Parse until audio's
  maxPts reaches ~currentTime + 30s, then sleep and re-check.

## Pre-registration: post-D2-instrumentation session

**Predicted positive (feed-side starvation, hypothesis 1):**
- Video SB's `AVIO-WAIT` fires repeatedly with `bytesFed` not advancing on
  video SB while audio SB's `bytesFed` continues to grow.
- YouTube's ABR has decided to stop feeding video, likely as a reaction to
  our readyState transitions on the video SB.
- Fix is on the YouTube-facing side: review what readyState transitions
  look like from JS's perspective, consider less aggressive drop behavior.

**Predicted negative (parser-side stall, hypothesis 2):**
- Video SB's `demuxer: av_read_frame STALL` fires with `ring.size > 0`
  and `bytesFed` advancing — YouTube IS feeding but parser can't assemble
  packets.
- Audio SB does not stall (different stream structure).
- Fix is in matroskadec/avformat handling — likely a stream-specific
  structure at the boundary PTS (Cluster, Cue, codec-private data).

**Predicted third (both):** both heartbeats fire — YouTube intermittently
feeds, parser intermittently stuck. The interleave pattern in the log will
reveal which side drives the other.

**Discriminator:** the `bytesFed` field. If it advances on video SB during
the stall, parser is stuck. If it doesn't advance, YouTube stopped feeding.

### ~~D1. Missing `seg.videoTracks.append` in fMP4 init path~~ — FIXED 2026-08-06
- **File:** `SourceBufferPrivateFFmpeg.cpp:616-620`
- **Mechanism:** `parserFoundVideo` branch constructs `VideoTrackInformation vt`
  but never appends to `seg.videoTracks`. Audio block just below does append.
- **Consequence:** Every fMP4 video codec (av01, avc1, hev1) arrives at
  `SourceBuffer::sourceBufferPrivateDidReceiveInitializationSegment` with
  `nVideoTracks=0`, fires the empty-segment check at `SourceBuffer.cpp:1128`,
  `appendError(true)` runs synchronously, YouTube tears down the buffer.
- **Why VP9 worked:** YouTube serves VP9 via WebM, which uses
  `tryFinalizeWebmInit` where the append is correct.
- **Why this investigation took weeks:** the `MediaPlayerPrivateFFmpeg.cpp:147`
  comment about "steering YouTube to VP9/WebM bypasses the avc1 append path's
  memmove crash" was a misdiagnosis. The actual defect was this missing append,
  which affected all fMP4 codecs equally. The steer-to-VP9 heuristic
  accidentally avoided the bug for codecs with WebM alternatives.
- **Fix applied:** added `seg.videoTracks.append(WTFMove(vt));` at line 620.
- **Capability decision (same cycle):** av01 declined in `supportsType` on
  measured decode-throughput grounds. AV1 decode measurement (synthetic
  SVT-AV1 640×360 @ 30fps, 300-frame clip) on the **macmini test target
  only** (Macmini3,1, Core 2 Duo P8700 @ 2.53GHz, 9400M — no AV1 hardware
  decode):
  - libdav1d (system ffmpeg 8.1.1, via MacPorts): **370–650 fps** depending
    on background load (lower number under YouTube-in-WebKit load; higher
    with system idle). At 30fps source, this is 12–22× real-time — fast
    enough for real-time playback. If we bundle dav1d, AV1 becomes viable.
  - libaom-av1 (system ffmpeg 8.1.1): ~270 fps (cold measurement).
  - Native av1 (system ffmpeg 8.1.1, far faster than our 4.4.1 av1dec):
    **FAILS to decode the test clip at all** (AVERROR_INVALIDDATA on every
    packet).
  - Our bundled 4.4.1 native av1dec is older and less capable than 8.1's
    native av1; will certainly fail on YouTube-typical AV1 streams too.
    Accepting av01 would let init succeed (post-D1) then fail at media
    decode → same teardown cycle, one step later.
  - **Future-decision note:** the dav1d number (~370 fps conservative,
    on-target) is the relevant input for "should we bundle dav1d to support
    AV1 properly." The earlier "650 fps" figure was a hot-cache measurement
    with system idle; use 370 fps as the conservative baseline.
- **Steer-to-VP9 comment at MediaPlayerPrivateFFmpeg.cpp:147** updated to
  document the D1 history; the heuristic's effect is unchanged in practice
  (we still advertise WebM + H.264 fMP4, just no longer claim the avc1 path
  has a memmove crash).

## Active residuals (root cause unknown)

### R1. Crash class — JSC GC sweep SIGBUS + FFmpegDemuxer pushBytes SIGTRAP
- Never reproduced under instrumentation. Two crashes captured early; both
  stack traces pointed at unrelated subsystems (JSC sweep, OpenSSL allocator
  during TLS cert eval). Likely heap-metadata corruption from a use-after-free
  elsewhere.
- **Status:** open. Condition removed when D1 lands and AV1 negotiation
  changes; may become harder to reproduce.

### R2. ~~Fixed boundary at PTS 22.560s~~ — folded into R3, 2026-08-06
- 22.560s appeared in the first report and was treated as a fixed boundary.
- Sharpening analysis showed it is NOT universal: the vp9-only run stalled
  at **25.920s**, the diag-av1-attempted run stalled at **22.240s/22.560s**,
  different sessions produce different plateau values.
- No 22.56/22560 constant exists in the source code (grepped).
- **Conclusion:** maxPts plateau is a *symptom*, not a *cause*. It marks
  where parsing/demuxing happened to stop before R3 walked the clock past.
  Folded into R3.

### ~~R3. Free-running media clock past buffered end~~ — FIX APPLIED 2026-08-06
- `clockSec` advances past `maxPts` (the buffered end) during every stall
  observed. The media element never signals starvation, never drops to
  HaveCurrentData, and nothing upstream backs off or recovers.
- Plateau analysis from one 9-minute VP9 session, every plateau ≥3s:

  | SourceBuffer | maxPts plateau | plateau dur | clock at end | clock−maxPts |
  |---|---|---|---|---|
  | 0x14428e288 | 25.920s | 56s | 80.756s | **+54.8s** |
  | 0x14428e288 | 15.560s | 4s | 16.040s | +0.48s |
  | 0x1470c21b0 | 27.862s | 41s | 68.797s | **+40.9s** |
  | 0x1470c21b0 | 12.313s | 6s | 15.539s | +3.2s |
  | 0x1470c21b0 | 23.290s | 4s | 24.439s | +1.1s |

- Every single plateau has clockSec walking past maxPts. R2 and R3 are the
  same defect seen from two ends. The pinned maxPts is where parsing stopped
  while the clock kept walking.
- **Root cause found:** two compounding defects.
  1. `MediaPlayerPrivateFFmpeg::computeAndCacheEffectiveClock` had stall
     detection already implemented but gated under `#if USE(GSTREAMER_GL)` —
     dead code in FFmpeg-only builds, where `maxPts = -1` always and the
     `rawClock > maxPts` clamp never fires. rawClock walks forever.
  2. `SourceBufferPrivateFFmpeg::recomputeAndPushReadyState` hardcoded
     `currentTime = MediaTime::zeroTime()` (Plan 1 stub), turning the
     readyState position check into an existence check. readyState stayed
     at HaveFutureData whenever any data was buffered past 0.5s, regardless
     of where playback actually was.
- **Fix applied (both in same build):**
  1. Added `std::atomic<double> m_maxDecodedPts` to MediaPlayerPrivateFFmpeg
     with a public `setMaxDecodedPts(double)` setter. SourceBufferPrivateFFmpeg
     pushes its maxPts into the player after every `updateWebmBufferedFromDemuxer`.
     Removed the `#if USE(GSTREAMER_GL)` gating — the stall clamp is now live
     in FFmpeg-only builds. Added resume hysteresis (require 1.5s of headroom
     past the freeze position before unfreezing) to prevent per-vsync flapping.
  2. `recomputeAndPushReadyState` now reads real `currentMediaTime()` from
     the player (with null-guard for `m_mediaSource` during teardown).
     Added asymmetric hysteresis: drop below 0.25s buffered-ahead (conservative
     — signal starvation immediately), restore above 1.5s (require clear
     headroom before declaring recovery). Drop edge has no debounce.
- **Layering verified:** all `recomputeAndPushReadyState` call sites are
  main-thread only (3 sites, all inside ASSERT-isMainThread functions).
  `setMaxDecodedPts` is called from main thread; the atomic is read from
  the display-link thread with relaxed ordering (sufficient for "recent
  value" semantics). `playerPrivate()` returns a reference, can't be null
  independently of `m_mediaSource`.

### R4. Implausibly high demuxer packet counter
- `packetCount=124500` observed on a single audio demuxer instance across
  ~90s wall time = ~1383 pkt/s. Not plausible for Opus (~50 Hz frame rate)
  or VP9 (24-30 Hz frame rate).
- The counter increments somewhere in `FFmpegDemuxer::readFrameLoop`. Either
  it's misnamed (counts something other than successful av_read_frame
  returns) or the demuxer is re-parsing the same data.
- **Status:** open. New instrumentation doesn't directly probe this; would
  need a separate counter that distinguishes new vs. re-emitted packets.

### R5. Presentation throughput is genuinely low (REOPENED 2026-08-07)
- Original "518 over 76s = 7fps" was dismissed as churn artifact based on
  a single different capture showing 22-31 fps in pre-wall window. That
  dismissal was wrong.
- **Direct measurement in D3-D2 capture pre-wall window** (well before
  25.9s media PTS, single pair lifetime):
  ```
  15:15:05 presentedCount=36 delta=10 = 10 fps
  15:15:08 presentedCount=37 delta=1  = 1 fps
  15:15:09-27 STUCK at 37 (0 fps for 19+ seconds)
  ```
  ~0 fps sustained across 19+ seconds during what should be the healthy
  pre-wall window. R5 is real.
- `presentedCount=518` recurring across builds (518, 615, 518) is
  suspicious — same value across multiple sessions. Worth checking whether
  the counter is per-instance and actually increments vs being reset or
  capped.
- D3 pacing reduced CPU from 149% → 92% but did NOT improve presentation
  throughput. So R5 is not CPU-starvation of the present path by the
  parse loop. The bottleneck is elsewhere in the present pipeline
  (texture upload, format conversion, vsync gating — still unmeasured).
- **Measurement plan still open:** presentations/sec across a quiet 30s
  window with no SourceBuffer teardown, plus per-stage timing in the
  present path. The pre-wall window data above is the first direct
  measurement; the throughput is genuinely ~0 fps, not just churn.
- **Relationship to D2:** D2 (video parser stall) caps the data
  available to present, but R5 (presentation throughput) is independent —
  even when video data IS available, presentation is too slow. Both need
  fixing; neither is a consequence of the other.

## Closed residuals

### ~~C1. Deferred-sample queue leak~~ — 2026-08-06
- DEFERRED-SNAPSHOT instrumentation showed the queue oscillates with an
  incrementing `shrank` counter (14728 → 13368 → 12217 over three 5s
  snapshots). Not a monotonic leak. Take off the leak list.

## Pre-registration: post-D1 session (this cycle, three outcomes)

D1 fix landed; av01 declined in supportsType; avc1 still advertised; WebM
path unchanged. Three outcomes to keep distinct:

**Positive (R3 isolation on familiar substrate):**
- YouTube does not attempt `video/mp4` at all (av01 declined by
  supportsType, no avc1 probe either). Session lands on VP9/WebM as before.
- R3 reproduces — clockSec walks past maxPts during stalls. The clock-gate
  fix becomes the next clear target.
- This is the desired outcome for this run: R3 isolated, no new variables.

**Negative (R3 still present despite D1):**
- R3 reproduces on VP9/WebM with no AV1 churn. The free-running clock is
  NOT caused by anything in the fMP4/AV1 path — confirmed substrate-independent.
- This is the most informative negative outcome.

**Third (avc1/MP4 path activated for the first time):**
- D1 fix + avc1 advertisement means YouTube may successfully negotiate
  avc1/MP4 and run the fragmented-MP4 media path (moof/mdat walking,
  sample-table handling). **This path has never executed past the moov
  in any prior session.** Expect novel failure modes — moof/mdat walking,
  sample-table handling, the whole fMP4 media route is untested.
- These failures are NOT regressions of D1. They are pre-existing latents
  in the fMP4 media path that D1 simply unblocked. Read them as a new
  defect class (D2+), not as D1 failing.
- If this session goes avc1/MP4, R3 isolation is confounded (two variables
  changed). Stop, capture, plan a deliberate avc1/MP4 session as its own
  experiment with its own pre-registration, then return to VP9 for R3 work.

## Pre-registration: post-R3-fix session

R3 fix applied (clock gate live in FFmpeg builds + real currentTime in
readyState check + asymmetric hysteresis on both). VP9/WebM substrate
unchanged. D1 fix from prior cycle still in place.

**Predicted positive (R3 made observable, recoverable):**
- When video SB's buffered no longer covers currentTime, clock FREEZES at
  maxPts (not walks past). readyState drops to HaveCurrentData/HaveMetadata
  within 0.25s of buffered-ahead going below threshold.
- YouTube's JS observes the drop as a buffer underrun, waits for `progress`
  or `canplay` instead of churning SourceBuffers.
- The freeze becomes a recoverable underrun, not a terminal stall. maxPts
  resumes advancing when more data arrives, clock unfreezes after 1.5s of
  headroom.
- Visual: playback pauses briefly when buffer runs out, resumes when data
  arrives. Watchable, if choppy.

**Negative 1 (R5 binding):** clock clamps correctly, readyState drops, but
presentation throughput is the binding constraint — video sustains ~7 fps
(R5) regardless of clock behavior. Watchability unchanged. R5 becomes the
next clear target.

**Negative 2 (YouTube misreads drop):** YouTube's JS treats the readyState
drop as fatal, abandons the session (new video load). Worse than today.
Fallback: relax the drop threshold or add debounce.

**Negative 3 (startup regression):** initial readyState never advances
because `m_mediaSource` is null on first call and the fallback currentTime=0
combined with hysteresis keeps it stuck. Fallback: initialize maxPts from
the first append before the player is wired.

**Negative 4 (hysteresis too aggressive):** clock freezes on minor underruns
and never recovers because maxPts grows in small steps that don't reach the
1.5s resume threshold. Visual: playback halts even though data is arriving.
Fallback: lower resume threshold to ~0.5s.

**Bonus:** if R5 is the binding constraint, presentation throughput
measurement (already planned) becomes the immediate next target. The R3
fix is still correct independently — without it, R5's slow drain is
invisible to the player and unrecoverable.

## Pre-registration: presentation throughput (R5, future)

Not yet started. Plan:
- Log per-frame wall-clock at each present-path stage (texture upload,
  format conversion, vsync wait) to identify the bottleneck
- Measure presentations/sec over a steady 30s window where playback is
  healthy (early in a session, before R3-style stalls develop)
- Compare against source framerate (30 fps) to confirm R5
- If confirmed: replace glTexImage2D-per-frame with persistent PBOs or
  glTexSubImage2D, eliminate CPU-side format conversion (use RBG_888 or
  direct YUV upload if 9400M supports it)
