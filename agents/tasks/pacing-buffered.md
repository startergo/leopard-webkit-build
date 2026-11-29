# Task: pacing-buffered — keep the playback clock inside the buffered ranges the PAGE sees

## Context (already merged on your base branch; keep it working)

- display-link forward re-seat (pacing_logic.h chooseEffectiveClock etc.; gate cases 1-4)
- audio-master forward re-seat (audioMasterShouldReseatVideo + reseatVideoForStalledAudioMaster; cases 5-8)
- avioReadPacket int-overflow fix (do not touch)

With those deployed, YouTube video plays but freezes at ~45s, YouTube rebuilds the MediaSource, plays
again, freezes again.

## Live evidence (YouTube, slmacpro)

Queried from the page with `do JavaScript` while frozen, three samples 3s apart:
```
t=76.96 rs=1 paused=false vw=854x480 el.buffered=[0.00-0.27 4.03-43.83 45.30-66.23] vpq=0/0
t=76.92 rs=1 ...                     el.buffered=[0.00-0.27 4.03-49.90 52.10-66.23]
t=76.87 rs=1 ...                     el.buffered=[0.00-0.27 4.03-36.53 38.47-66.23]
```
- currentTime 76.9 is OUTSIDE every buffered range (last end 66.23) => YouTube "buffer health 0";
  readyState=1 (HAVE_METADATA).
- currentTime drifts slightly BACKWARD while playing (76.96 -> 76.92 -> 76.87).
- the middle gap moves between samples: YouTube is evicting (SourceBuffer.remove) and re-appending.
- getVideoPlaybackQuality() returns 0/0 (Stats for nerds: "Frames unknown"); webkitDecodedFrameCount is
  undefined.
- the player log shows YouTube re-appending the same segments over and over: bytesFed 512MB (video) and
  276MB (audio) for ~80s of 854x480 VP9 + Opus; the video demuxer re-parses the 8.4-16.7s window
  repeatedly (54,800 frames decoded by 49s of playback, ~37x the real count), all dropped as
  "behind-displayed".

## Root cause

Two independent notions of "buffered":
- WebCore's SourceBuffer sample map: honours remove()/eviction, produces HTMLMediaElement.buffered
  (via m_mediaSourceClient->buffered() / MediaSource), which is what YouTube reads.
- our FFmpeg pipeline: demuxes from its own byte ring and drives the clock from what IT parsed
  (m_maxDecodedPts, decoded/rejected frames, audio device position). It never sees remove().
The clock therefore runs past the end of what the page considers buffered. A real MSE player never
advances currentTime past the end of the buffered range containing it: it holds there (readyState
drops to HAVE_CURRENT_DATA, 'waiting' fires) and the page appends, or seeks over a gap (our seek()
handles that). We break that contract, so YouTube sees impossible state and loops.

Note: MediaPlayerPrivateFFmpeg::buffered() returns a union of *platform* ranges (with a fake
[0, clock+30] fallback); it is NOT what the page reads in MSE mode (its buffered-probe log never fired).
Do not use it as the clamp source.

## What to implement

1. pacing_logic.h (pure, no WebCore/WTF/FFmpeg includes; template over the range type, because the test
   declares `struct BufferedRange { double start; double end; }` before including the header):
   - `template<typename R> double clampClockToBuffered(double prevClock, double proposed, const R* ranges, unsigned count, double gapJumpSec);`
     If prevClock is inside a range [start, end] (inclusive of end) return min(proposed, end) (and never
     below range start if proposed went backward out of the range — keep inside). If prevClock is not
     inside any range: if the next range's start is within gapJumpSec after prevClock, return that start
     (or min(proposed, that range's end) if proposed is already past the start); otherwise return
     prevClock (hold). count==0 => return prevClock.
   - `template<typename R> bool bufferedContains(const R* ranges, unsigned count, double t);`
2. A thread-safe snapshot of the ELEMENT-VISIBLE buffered ranges for the display-link thread:
   m_mediaSourceClient->buffered() is main-thread only. Refresh a snapshot (e.g. a small Vector of
   {start,end} under its own lock, or a fixed-size array + seqlock) on the main thread whenever buffered
   can change: after each append completes / samples are added (SourceBufferPrivateFFmpeg paths that
   already call updateWebmBufferedFromDemuxer or notify the client), after remove/eviction, on seek, and
   periodically (the existing timeChanged/timeupdate cadence) as a safety net. Read it in
   computeAndCacheEffectiveClock without taking main-thread-only objects.
3. Apply clampClockToBuffered to EVERY path that publishes a clock in computeAndCacheEffectiveClock:
   the audio-master return, the wall-clock path, the display-link re-seat and the audio-master re-seat.
   Re-seat targets must satisfy bufferedContains (if the frontier is not inside an element-visible range,
   do not re-seat onto it). Use gapJumpSec = 0.5. While no snapshot exists yet (before the first ranges),
   keep current behaviour. When the clock is held at a range end, also stop the audio from running ahead
   of it (the audio device position is the master on YouTube): pick the minimal correct mechanism (e.g.
   treat "held at range end" like the existing hold path so the published clock does not move; consider
   whether the renderer must be paused/flushed when it plays past the held clock) and explain it.
4. Make sure readyState follows: check how MediaSource/HTMLMediaElement derive readyState from buffered
   vs currentTime in this tree (MediaSource::monitorSourceBuffers or equivalent) and confirm that a held
   clock inside a range yields HAVE_CURRENT_DATA/'waiting' and resumes when data arrives. If our player
   overrides readyState/networkState anywhere in a way that defeats this, fix it.
5. Investigate the slight backward drift of currentTime while playing (76.96 -> 76.87). Report the cause;
   fix it if it is in the clock paths you are touching (a published clock must be monotonic while
   playing, except on seek).
6. Playback-quality metrics: implement
   `Optional<VideoPlaybackQualityMetrics> videoPlaybackQualityMetrics()` (MediaPlayerPrivate.h) in
   MediaPlayerPrivateFFmpeg: totalVideoFrames = decoded frames handed to presentation (or presented +
   dropped), droppedVideoFrames = frames dropped as late/behind-displayed/cap-rejected-and-discarded,
   displayCompositedVideoFrames = presented. Also override decodedFrameCount()/droppedFrameCount()
   consistently. Use the existing counters (m_decodedFrameCount, m_presentedCount, drop counters) or add
   atomics where needed.

## Offline gate (you CAN run it; you canNOT build or run the browser)

From your worktree root:
    ../../../tests/offline/run-pacing-test.sh .
It fails to compile now (clampClockToBuffered / bufferedContains missing). Read the contract with
`cat ../../../tests/offline/pacing_logic_test.cpp` (outside the worktree). Cases 1-8 must stay passing;
cases 15-21 must pass. (There are no cases 9-14; they were removed.)

## Steps

Implement 1, run the gate to 0 failures; then 2-6 in the live code. Commit by explicit path
(git add <files> && git commit). Writable area: ONLY Source/WebCore/platform/graphics/ffmpeg/ — if a
readyState fix truly needs a file outside it, describe the exact change under MANUAL in your report
instead of editing it. Finish with a report: mechanism; exact file:line changes; where the snapshot is
refreshed and why that covers every buffered change; the lock/threading analysis; how audio is kept from
running past a held clock; the readyState analysis; the backward-drift cause; the metrics mapping; gate
output pasted; and what needs build/YouTube verification (expected: currentTime always inside
video.buffered, Stats for nerds buffer health > 0, Frames populated, no MediaSource rebuild at ~45s).
Do not finish until the helpers exist, every clock path is clamped, and the gate shows 0 failures.
