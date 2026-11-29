# Task: pacing-behind — re-seat the clock BACKWARD when fresh content keeps arriving behind it

## Context (both forward re-seats are already merged on your base branch)

Your branch already contains, and you must keep working:
- the display-link forward re-seat (pacing_logic.h chooseEffectiveClock / hasHealthyFrontierBeyondBridge /
  presentAnchorPts, and the re-seat branch in computeAndCacheEffectiveClock), gate cases 1-4;
- the audio-master forward re-seat (audioMasterShouldReseatVideo + reseatVideoForStalledAudioMaster in
  MediaPlayerPrivateFFmpeg.cpp, which flushes the audio renderer), gate cases 5-8;
- the avioReadPacket int-overflow fix in FFmpegDemuxer.cpp (do not touch).

## The bug (live, YouTube, with both forward re-seats deployed)

Progress was real (797 frames presented vs 92 before, ring consumed, no crash), then a new freeze in
the OPPOSITE direction:

1. Audio (master) ran ahead: audio parsed to ~60s and decoded/played to ~40s while video presentation
   stalled near 26s (video buffered only to ~30s). With audio as master the clock followed audio to
   39.98s. (The audio-master branch deliberately has no decoded-frontier clamp.)
2. YouTube then re-appended from ~20s WITHOUT calling seek(): `[FFmpeg MSE D3] resetPtsForSeek` was
   logged 0 times (seek() always calls it), while the audio demuxer logged 401
   `queue: backward jump 59.975 -> 19.994` events.
3. Now everything new is behind the clock:
   - video: `drain-probe: decoded=34040 presented=797 playhead=19.767s` — note `playhead` in that log is
     the PTS of the frame JUST DECODED (enqueueDecodedFrame sets m_lastPresentedPts = ptsSeconds; the
     name is misleading), so decode runs at ~20s while the clock sits near 40s; every frame is discarded
     as late; decoded climbs ~400/s while presented is flat.
   - audio: audioPumpGate drops any packet with pts + 1.0 < clock, so all ~20s audio is dropped; the
     renderer stays in UNDERRUN with its clock frozen at 39.983 (`rejected=3797 ... clock=39.983 UNDERRUN`).
4. Both existing re-seats only move the clock FORWARD onto a frontier ahead of the display, so neither
   fires (AUDIO-RESEAT=0, RE-SEAT=0). Permanent freeze.

## What a correct fix must do

Detect "fresh decoded video keeps arriving far BEHIND the clock, and nothing has been presented for a
grace period, and no seek happened" and perform an INTERNAL re-seat BACKWARD onto the newest decoded
arrival. That re-seat is effectively an internal seek and must reset every piece of monotonic state that
would otherwise reject the earlier content:
- clock: m_clockBase / m_clockAnchor / m_effectiveClockSec to the target, m_clockStalled=false,
  m_stallFreezePos=-1, m_reseatFloorPts=-1, m_reseatSince reset;
- decoded frontier: m_maxDecodedPts to the target (it is monotonic within a run; seek() resets it for
  the same reason);
- present pipeline: m_presentPipeline->resetForSeek(target) — its displayed watermark (~26.5s) would
  otherwise reject frames at ~20s;
- rejected-frame evidence m_lastRejectedFramePts = -1 and the audio-progress baseline
  m_lastAudioMasterPosSec = -1;
- audio: m_audioRenderer->flush() (same reasoning as the audio-master re-seat: shiftClock would add a
  permanent offset);
- demuxers: pushClockToPacingDemuxers(target) and clear their per-stream pacing PTS the way seek() does
  (resetPtsForSeek on each registered demuxer) so pace-parked workers are not stranded by the old,
  far-ahead PTS values.
Mirror what seek() does, but it must be safe to run from where you call it: computeAndCacheEffectiveClock
runs on the display-link thread UNDER m_presentLock, while seek() runs on the main thread and takes
m_presentLock itself. Do not call seek() from under the lock, and check the documented lock order
(m_audioPumpLock / pacing-demuxers lock / m_presentLock, see the comments near the audio-master re-seat)
before taking any other lock — if clearing demuxer pacing PTS cannot be done safely from the display
thread, defer it (e.g. flag it and perform it from a thread that may take those locks) and explain why.

Must NOT fire: for an ordinary slightly-late frame; while frames are still being presented; when nothing
is arriving; when arrivals are within kGapBridgeSec of the clock; before kReseatGraceSec of no presents.
Rate-limited log: `[FFmpeg MSE] pacing BACK-RESEAT [n]: clock=... displayed=... newestDecoded=...
sincePresent=... -> clock=...`.

Inputs you need that may not exist yet:
- newest decoded arrival PTS: available as m_lastPresentedPts (set in enqueueDecodedFrame); you may rename
  or add a clearer atomic, but keep the drain-probe log working.
- seconds since the last successful present: add a timestamp updated wherever m_presentedCount is
  incremented (present path), read on the display-link thread.

Run the check on every computeAndCacheEffectiveClock tick BEFORE both the audio-master branch and the
wall-clock path (the observed freeze is under audio-master, but the same refeed can happen video-only).

Optional, report only (do NOT implement unless trivial and gated): the root enabler is audio running far
past the video's presentable range. Note in your report whether the audio-master clock should be held at
the video's decoded/buffered frontier when video exists, and what that would change.

## Your offline gate (you CAN run this; you canNOT build or run the browser)

From your worktree root:
    ../../../tests/offline/run-pacing-test.sh .
It currently FAILS TO COMPILE because pacing_logic.h does not define `behindClockShouldReseatBackward`.
Read the contract with `cat ../../../tests/offline/pacing_logic_test.cpp` (outside the worktree;
read_file is worktree-only):

    struct BehindClockInputs { double clockSec; double displayedPts; double newestDecodedPts;
                               double secondsSincePresent; double gapBridgeSec; double graceSec; };
    bool behindClockShouldReseatBackward(const BehindClockInputs&);

Case 9 (clock 40, displayed 26.5, newest 20.3, 5s since present) => true. Cases 10-14 => false
(ordinary late frame; presentation still moving; no arrivals; within bridge; before grace). Cases 1-8
must stay passing. Define it generic over the struct (template), like the existing helpers, because the
test declares BehindClockInputs before including the header.

## Steps (implement, do not just describe)

1. Add behindClockShouldReseatBackward to Source/WebCore/platform/graphics/ffmpeg/pacing_logic.h (pure).
   Logic: newestDecodedPts >= 0 AND clockSec - newestDecodedPts > gapBridgeSec AND
   secondsSincePresent >= graceSec.
2. Run the gate until "PASS: 0 failures" (all 14 cases).
3. Add the present timestamp and wire the check + backward re-seat in MediaPlayerPrivateFFmpeg.cpp as
   described, resetting all the state listed above, with lock safety.
4. Commit by explicit path (git add <files> && git commit). Finish with a report: mechanism, exact
   file:line changes, the full list of state you reset and why, lock-order analysis, why it cannot fire
   during normal playback, the gate output pasted, the optional audio-clamp note, and what needs
   build/YouTube verification by the supervisor.

Writable area: ONLY Source/WebCore/platform/graphics/ffmpeg/. Do not finish until pacing_logic.h defines
the function, the live code calls it and performs the backward re-seat, and the gate shows 0 failures.
