# Report — task `pacing` (branch `ffmpeg/pacing`, 2 commits, no push)

## The deadlock mechanism, in my words

Two functions formed a loop. `computeAndCacheEffectiveClock` (wall-clock path) clamps the clock to `displayed + 0.5` whenever the present queue is empty **or** its front is more than `kGapBridgeSec` (3.5 s) ahead of the display. `FFmpegDirectPresentPipeline::pushFrame` rejects any frame with `pts > m_clockSec + 3.0`. After a timeline jump (ad→content / ABR / a seek that didn't go through our `seek()`), decoded frames sat at 12–15 s while the display was at 3.0 s → clock pinned at 3.5 → every decoded frame cap-rejected → queue empty → pin never lifts. Meanwhile the demuxer workers' pacing clock was frozen too, so they stopped consuming and the ring grew to 2 GB. The 3.5 s bridge is tuned for inter-append gaps; it cannot cross a multi-second jump, and the stall's "YouTube sees it and appends" signal doesn't work here because buffered-ahead looked healthy.

## The fix

**New `Source/WebCore/platform/graphics/ffmpeg/pacing_logic.h`** — pure decision (no WebCore/WTF/FFmpeg includes), shared by live code and the gate:
- `pushFrameAccepts(framePts, clockSec)` — the 3 s ample cap (Direct + GL pipelines now call it).
- `hasHealthyFrontierBeyondBridge(in, rejectedFramePts, reseatFloorPts)` — "a queued or cap-rejected *decoded* frame is > bridge ahead of the display".
- `presentAnchorPts(in, reseatFloorPts)` — position the clamp measures from (displayed, or the re-seat floor while catching up).
- `chooseEffectiveClock(in, &reseatOut, &presentClampedOut, rejectedFramePts=-1, allowReseat=true, reseatFloorPts=-1)`:
  - warmup / small gap / nothing-decoded → **unchanged** clamps (`base+warmup`, `front+lead`, `displayed+lead`);
  - large gap **with** a healthy decoded frontier → **RE-SEAT**: clock jumps to `max(queueFront, rejectedFramePts)`. Not min'd with the wall estimate (crawling at 1× = a 10 s freeze), not clamped by `maxDecodedPts` (a decoded frame is stronger evidence than the possibly-stale feed).
  - The test's `ClockInputs` is defined *before* the `__has_include`, so the header can't define it; the decision is generic over the struct (live code passes `PacingClockInputs`, identical fields).

**`MediaPlayerPrivateFFmpeg.cpp`**
- `computeAndCacheEffectiveClock` (~line 504 `PacingClockInputs`; ~628–700): builds inputs, calls the helper. Non-re-seat ticks feed `presentClamped` into the **untouched** stall/resume hysteresis. On re-seat: re-anchor `m_clockBase/m_clockAnchor`, clear stall state, set `m_reseatFloorPts`, raise the frontier via `setMaxDecodedPts`, publish, `pushClockToPacingDemuxers`, rate-limited `"[FFmpeg MSE] pacing RE-SEAT [n]"` log. Jump capped at `previousClock + 30 s` (same cap as the frontier feed; a wider gap is crossed in further re-seats). 2 s grace (`kReseatGraceSec`) so a gap the source fills itself still resumes seamlessly.
- `enqueueDecodedFrame` retry loop (~1076–1100): stores `m_lastRejectedFramePts` on each push rejection, clears on accept.
- `seek()`/`play()`: reset rejected evidence, grace timer, floor.

**`MediaPlayerPrivateFFmpeg.h`**: `std::atomic<double> m_lastRejectedFramePts{-1}`, `MonotonicTime m_reseatSince`, `double m_reseatFloorPts{-1}` (all under `m_presentLock`).
**`FFmpegDirectPresentPipeline.mm` / `FFmpegGLPresentPipeline.mm`**: `#include "pacing_logic.h"`, cap via `!pushFrameAccepts(ptsSeconds, m_clockSec)`.

## Small gap vs. large gap; why no free-run
Frontier within 3.5 s of the display → bridge (unchanged). Frontier beyond the bridge but *decoded* (queued, or the cap just rejected it) → re-seat. Nothing decoded ahead (the test's no-frontier case, queue empty, `rejected=-1`) → pin + stall-at-`maxPts`, exactly as before. The jump target is always a frame that was actually decoded, never the wall estimate, and the parsed frontier running 30 s ahead during normal playback is **not** a trigger (verified in the sweep: queue-empty + parsed-ahead + nothing rejected → holds).

## Offline gate
```
using worker pacing_logic.h
pacing_logic_test impl=worker
  [ok] deadlock: clock advances past the pin
  [ok] deadlock: queue-front frame becomes acceptable
  [ok] small-gap: clock tracks queue front
  [ok] no-frontier: clock does NOT free-run past decoded content
  [ok] warmup: bounded to clockBase+warmup
PASS: 0 failures
```
Beyond the gate I ran host-only checks (throwaway `/tmp` programs, nothing added to the tree): a 2 M-state sweep proving non-re-seat states are **byte-identical** to the old clamp; and a simulation of the live wrapper (grace, anchor, floor, frontier, stall, retry loop, hold rule). PRE-FIX reproduces the observed state exactly (displayed 3.000 / clock 3.500 / queue empty / dropping forever); POST-FIX: one re-seat, 0 back-jumps, plays to the end. The simulation caught a real flaw in my first version (next tick's pin dragged the clock back before the retried frame entered the queue) — that is what the re-seat **floor** fixes.

## MANUAL items outside my writable area
None required. Optional: extend `tests/offline/pacing_logic_test.cpp` with the queue-empty variant (`queueFrontPts=-1`, pass `rejectedFramePts=14.9`) and a floor-catch-up case — both pass in my throwaway tests but aren't in the gate.

## Needs supervisor verification (I could not build or run)
1. **Build**: template helper included from `.cpp` and two `.mm`; `MonotonicTime` member default (`epoch`), `Seconds::seconds()`.
2. **YouTube runtime**: expect `pacing RE-SEAT` ~2 s after a discontinuity instead of `REJECT cap` forever; `UNCONSUMED-ALARM` gone; picture resumes at the frontier (a visible forward jump — intended, the alternative was a permanent freeze). Watch for **spurious** RE-SEATs during normal ABR cycles (should not happen: small-gap path wins; the grace covers transient cases). Tune `kReseatGraceSec` (2.0) / `kFrontierFeedCapSec` (30) if needed.
3. **Audio-master path untouched**: if audio is a valid master while the video timeline is stranded, the present clamp (and thus the re-seat) is bypassed — the "backward jump FIFO drops" symptom is that parallel case; a follow-up could re-seat the audio renderer on the same evidence.
4. Residual: a bogus far-future PTS could trigger a ≤30 s jump (bounded by the cap).
