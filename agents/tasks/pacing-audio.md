# Task: pacing-audio — re-seat the VIDEO clock when audio is master and the video timeline is stranded

## Context: this is the follow-up to the pacing fix (already merged on your base branch)

The display-link present-clock re-seat (pacing_logic.h: chooseEffectiveClock + the
re-seat branch in computeAndCacheEffectiveClock) is ALREADY in your branch and fixes the
wall-clock-master case (single-clip video). It is verified by the first 4 cases of
tests/offline/pacing_logic_test.cpp (keep them passing).

A separate int-overflow crash in FFmpegDemuxer::avioReadPacket is also already fixed
(do not touch it).

**What is still broken:** on YouTube (always audio+video) the freeze persists. Live
evidence after deploying the display-link fix: `RE-SEAT=0` (the video re-seat NEVER
fired), `REJECT cap>0`, `UNCONSUMED-ALARM` still climbing, Safari no longer crashes but
video is frozen.

## Root cause: the audio-master path bypasses the whole video re-seat

In MediaPlayerPrivateFFmpeg::computeAndCacheEffectiveClock
(Source/WebCore/platform/graphics/ffmpeg/MediaPlayerPrivateFFmpeg.cpp, ~line 547), when
`m_audioRenderer` has a valid `playbackPosition()`, the function RE-ANCHORS the clock to
the audio position and RETURNS EARLY:

```cpp
if (m_audioRenderer) {
    double audioPos = m_audioRenderer->playbackPosition();
    const bool drainedAtEnd = audioPos >= 0 && m_eosMarked.load(...) && m_audioRenderer->isUnderrun();
    if (audioPos >= 0 && !drainedAtEnd) {
        ...                       // (sub-perceptual slack shiftClock, else HOLD at previous)
        m_clockBase = audioPos; m_clockAnchor = now; m_clockStalled = false;
        m_effectiveClockSec.store(audioPos, ...); pushClockToPacingDemuxers(audioPos);
        return audioPos;          // <-- early return; the video present-clamp / re-seat below never runs
    }
}
```

So the video present pipeline (displayedPts, queueFront, maxDecodedPts) is INVISIBLE to
this path. On a YouTube discontinuity the VIDEO timeline is stranded (displayed ~3s) while
a healthy decoded VIDEO frontier exists (~14s), but because audio is master the video
clock is never re-seated — and when audio ALSO underruns/stalls (its feed stranded by the
same discontinuity), the clock holds near the audio position forever. Permanent freeze.

## What a correct fix must do

While audio is master, DETECT when the video present pipeline is stranded beyond the gap
bridge from a healthy decoded VIDEO frontier AND audio is NOT making progress (underrun /
not advancing). In that case RE-SEAT the video clock onto the video frontier (reuse the
same evidence/logic as the display-link path) and re-anchor the audio renderer to match,
instead of returning the frozen audio position. When audio IS advancing normally, keep it
as master and do NOT re-seat (video is paced to audio; the parser running ahead is normal).
When there is no healthy video frontier to jump to, HOLD (let the source append).

The jump target is the decoded video frontier (queued frame, or a frame the video cap just
rejected — m_lastRejectedFramePts, already recorded by the display-link fix). Re-anchor the
audio renderer with its existing API (m_audioRenderer->shiftClock(delta) or flush + re-feed
— pick what is correct; shiftClock moves its anchor) so audio and the re-seated video clock
agree. Bound the jump the same way the display-link re-seat does (previousClock + 30s cap),
keep a grace window so a gap the source fills itself still resumes seamlessly, and rate-
limit a `[FFmpeg MSE] pacing AUDIO-RESEAT` log.

## Your offline gate (you CAN run this; you canNOT build or run the browser)

From your worktree root:
    ../../../tests/offline/run-pacing-test.sh .
It currently FAILS TO COMPILE because pacing_logic.h does not yet define
`audioMasterShouldReseatVideo`. The test (tests/offline/pacing_logic_test.cpp, read it with
`cat` — it is outside the worktree, read_file is worktree-only) declares:

    struct AudioMasterInputs { double audioPosSec; bool audioUnderrun; bool audioAdvancing;
                               double displayedPts; double videoFrontierPts; double gapBridgeSec; };
    bool audioMasterShouldReseatVideo(const AudioMasterInputs&);

Cases: 5 (audio master + underrun + NOT advancing + video frontier 14.0 beyond bridge of
displayed 3.0) => MUST return true. 6 (audio advancing normally, frontier far ahead) =>
false. 7 (frontier within the bridge) => false. 8 (frontier = -1) => false. The first 4
cases (the display-link re-seat) MUST stay passing.

## Steps (implement, do not just describe)

1. Add `audioMasterShouldReseatVideo(const AudioMasterInputs&)` to
   Source/WebCore/platform/graphics/ffmpeg/pacing_logic.h (pure, no WebCore/WTF/FFmpeg
   includes — same style as the existing helpers; it may be generic over the struct like
   chooseEffectiveClock is, or take AudioMasterInputs by the exact field names above).
   Logic: return true iff audio is master-but-stalled (audioUnderrun || !audioAdvancing)
   AND videoFrontierPts >= 0 AND videoFrontierPts > displayedPts + gapBridgeSec.
2. Run the gate until it prints "PASS: 0 failures" (all 8 cases).
3. Wire the REAL audio-master branch (~line 547 in MediaPlayerPrivateFFmpeg.cpp): before
   the early `return audioPos`, build an AudioMasterInputs from the audio renderer state
   (playbackPosition, isUnderrun, an advancing check you add — e.g. compare audioPos to the
   previously published clock / a stored last audioPos) and the video present pipeline
   (m_presentPipeline->displayedPts(), nextPtsToPresent() and/or m_lastRejectedFramePts,
   m_maxDecodedPts, kGapBridgeSec). If audioMasterShouldReseatVideo(...) is true, perform
   the video re-seat (reuse the display-link re-seat: re-anchor m_clockBase/m_clockAnchor to
   the frontier, set m_reseatFloorPts, setMaxDecodedPts, shift the audio renderer to match,
   pushClockToPacingDemuxers, log) and return the re-seated clock INSTEAD of audioPos.
   Otherwise fall through to the existing audio-master return unchanged.
4. Preserve the grace/floor/cap discipline from the display-link re-seat; do not re-seat
   every tick (use the same grace gate). Keep the existing audio slack/hold logic intact
   for the non-re-seat case.
5. Commit by explicit path (git add <files> && git commit). Finish with a report: the
   mechanism, exact file:line changes, how audio re-anchors to the re-seated video clock,
   why it can't fire while audio advances, the gate output pasted, and what needs
   build/YouTube verification by the supervisor.

Writable area: ONLY Source/WebCore/platform/graphics/ffmpeg/. Do not finish until
pacing_logic.h defines the function, the audio-master branch calls it, and the gate shows
0 failures (all 8 cases).
