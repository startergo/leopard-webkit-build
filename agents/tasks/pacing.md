# Task: pacing — fix the clock/cap deadlock that freezes YouTube video playback

## The bug (confirmed live + in code)

Single-clip MSE video+audio plays fine. On YouTube (separate audio+video SourceBuffers,
ad->content + ABR + seeks create timeline discontinuities), playback FREEZES ~3s in and
never recovers; the video demuxer ring buffer grows UNBOUNDED (observed 2 GB,
`UNCONSUMED-ALARM ... unconsumed=1949MB readOff=3531915` frozen while the ring kept
growing) — a memory-exhaustion risk on a 10.6 box, not just a freeze.

### Root cause — a circular clock/cap deadlock (two functions, one ffmpeg dir)

When a seek/discontinuity leaves the DISPLAYED position far behind a HEALTHY decode
frontier (observed: displayed≈3.0s, queueFront≈12.7s, decoded maxPts≈14.9s — an ~9-11s
gap), nothing can cross the gap:

1. `MediaPlayerPrivateFFmpeg::computeAndCacheEffectiveClock()`
   (Source/WebCore/platform/graphics/ffmpeg/MediaPlayerPrivateFFmpeg.cpp): the present
   clamp pins the clock to `displayedPts + kPresentLeadSec (0.5)` whenever the queue is
   empty OR `queueFrontPts > displayedPts + kGapBridgeSec (3.5)`. With an 11s gap the
   clock is pinned at ~3.5s.
2. `FFmpegDirectPresentPipeline::pushFrame()`
   (FFmpegDirectPresentPipeline.mm ~line 207): rejects any frame with
   `ptsSeconds > m_clockSec + 3.0` (the ample cap). With the clock pinned at 3.5s, every
   decoded frame at 12-15s is REJECTED ("pushFrame REJECT cap"), so the decoded queue
   stays EMPTY.
3. Empty queue -> `queueFrontPts` is -1/far -> clamp stays at displayed+0.5 -> clock
   never advances -> cap keeps rejecting. DEADLOCK. Decode runs ahead (`drain-probe
   decoded=260 presented=92`), frames are dropped as "gap-frame after 0.5s of rejects",
   the demuxer can't consume (readOff frozen) -> ring grows without bound.

The `kGapBridgeSec (3.5)` bridge and the `+3.0` cap are tuned for small inter-append
gaps; they cannot cross a multi-second timeline jump (seek/ad-boundary/ABR).

(The audio side also logs "backward jump" FIFO drops from the same discontinuity — that
is a parallel symptom; the video freeze above is the primary bug and the memory blow-up.
Fix the video clock/cap deadlock first. A /tmp evidence excerpt is in the task notes the
supervisor pasted; key lines: "pushFrame REJECT cap pts=12.733 clock=3.533",
"drain-probe decoded=260 presented=92 playhead=12.667", "UNCONSUMED-ALARM ... 2GB".)

## What a correct fix must do

When the displayed position is stranded far behind a decoded, presentable frontier (a
real gap from a seek/discontinuity, not a transient inter-append gap), the pipeline must
RE-SEAT onto the frontier instead of deadlocking: let the clock jump to (near) the queue
front / decode frontier so `pushFrame` accepts and the present loop resumes — WITHOUT
regressing the normal small-gap case (where the current displayed+0.5 clamp + stall-at-
maxPts behavior is correct and must be preserved) and WITHOUT free-running the clock wild
across a gap with NOTHING decoded (the warmup/stall path guards that today — keep it).

Think of it as: distinguish "small gap, wait for the bridge" (keep current behavior) from
"large gap but a healthy decoded frontier exists to jump to" (re-seat clock+display to the
frontier). The decode frontier (`m_maxDecodedPts`) and the present queue front
(`nextPtsToPresent()`) tell you a jump target exists. A jump should also unstick the
`pushFrame` cap (frames near the new clock become acceptable) and let the demuxer consume
(so the ring stops growing).

## Writable area / files

ONLY `Source/WebCore/platform/graphics/ffmpeg/`. The two functions above are the core;
you may add a small resetForSeek/re-seat on the present pipeline if needed (it already has
`resetForSeek(double)`). Do NOT change SourceBuffer/MediaSource append plumbing.

## Your offline gate (you cannot build or run the browser)

A host logic test reproduces the deadlock STATE as pure logic:
`../../../tests/offline/pacing_logic_test.cpp` — it models (displayed, clock, queueFront,
decodeFrontier, queueEmpty) and asserts the clock-advance decision BREAKS the deadlock for
the large-gap case while preserving the small-gap and no-decode cases. Run it:
  ../../../tests/offline/run-pacing-test.sh .
To make this meaningful you will likely need to EXTRACT the clock-advance decision from
computeAndCacheEffectiveClock into a small pure helper (same file, e.g.
`static double chooseEffectiveClock(const ClockInputs&)`) that both the real code and the
test call — so the fix is testable without the browser. That refactor is encouraged and
is within your writable area. If you change the decision's inputs/outputs, update the test
to match the real contract (don't weaken it to pass trivially).

## Report

The deadlock mechanism in your words; the exact clock/cap changes (file:line, before/
after); how you distinguish small-gap (preserved) from large-gap-with-frontier (re-seat);
why it can't free-run with nothing decoded; the pure-helper refactor if done; the offline
pacing_logic_test result (paste it); and what needs build/runtime (YouTube) verification
by the supervisor.
