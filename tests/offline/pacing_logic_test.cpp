// Offline logic test for the MSE present clock/cap deadlock (YouTube video freeze).
//
// The real bug lives in the interaction of two decisions in the ffmpeg media path:
//   (A) the effective-clock clamp in computeAndCacheEffectiveClock(), and
//   (B) the ample-cap accept/reject in FFmpegDirectPresentPipeline::pushFrame().
// This test models those decisions as PURE functions so the fix is verifiable on the
// host without building WebKit or running the browser.
//
// The worker should EXTRACT the real decision into a pure helper with this signature
// (in Source/WebCore/platform/graphics/ffmpeg/, same logic the live code uses) and make
// the real helper satisfy the SAME assertions this test encodes. Keep this test's
// contract; if you change inputs/outputs, update both sides to match — do not weaken it.
//
// Build/run: tests/offline/run-pacing-test.sh [SOURCE_DIR]
//   With no pacing_logic.h present it builds against the REFERENCE (buggy) model below
//   and FAILS the deadlock case — proving the test detects the bug. The worker adds
//   Source/WebCore/platform/graphics/ffmpeg/pacing_logic.h defining the SAME functions
//   with the fix; the runner prefers that header, and then the deadlock case must PASS.

#include <cstdio>
#include <cmath>

// ---- The decision inputs (what the live code has at each vsync) ----
struct ClockInputs {
    double clockBase;       // last published clock base
    double rawClock;        // clockBase + elapsed (free-running wall estimate)
    double displayedPts;    // last presented frame PTS (-1 if none shown yet)
    double queueFrontPts;   // PTS of the next presentable queued frame (-1 if queue empty)
    double maxDecodedPts;   // decode frontier (-1 if unknown)
    double warmupSec;       // kWarmupSec (2.0)
    double gapBridgeSec;    // kGapBridgeSec (3.5)
    double presentLeadSec;  // kPresentLeadSec (0.5)
};

// chooseEffectiveClock: returns the clock the present loop should publish this tick.
// pushFrameAccepts: whether pushFrame would accept a frame at framePts given the clock
//                   (the ample cap). cap = 3.0 in the live code.
//
// audioMasterShouldReseatVideo: the AUDIO-MASTER gap decision (follow-up fix).
//   When the audio renderer is the master clock, computeAndCacheEffectiveClock returns
//   the audio position EARLY (MediaPlayerPrivateFFmpeg.cpp ~line 547) and the whole
//   video present-clamp / re-seat path below is bypassed. On YouTube (audio+video SBs)
//   a discontinuity strands the VIDEO timeline (displayed ~3s) behind a healthy decoded
//   video frontier (~14s) while audio is the master; the video pushFrame cap keeps
//   rejecting, the video present loop never re-seats, and when audio ALSO underruns the
//   clock holds — permanent freeze (observed: RE-SEAT=0, REJECT cap>0, UNCONSUMED-ALARM
//   still climbing even with the display-link re-seat built in, because this path never
//   runs). The follow-up: while audio is master, if the video present pipeline is
//   stranded beyond the bridge from a healthy decoded video frontier AND audio is not
//   making progress (underrun / stalled), re-seat the video clock onto the video
//   frontier (and the caller re-anchors the audio renderer to match) instead of holding.
//   Must NOT fire when audio is advancing normally (audio stays master, video waits for
//   it) or when there is no healthy video frontier to jump to.

struct AudioMasterInputs {
    double audioPosSec;      // m_audioRenderer->playbackPosition() (-1 if none)
    bool   audioUnderrun;    // m_audioRenderer->isUnderrun()
    bool   audioAdvancing;   // audioPos moved since the last tick (progress)
    double displayedPts;     // video: last presented frame PTS
    double videoFrontierPts; // video: queued or cap-rejected decoded frame PTS (-1 none)
    double gapBridgeSec;     // kGapBridgeSec (3.5)
};

// behindClockShouldReseatBackward: the CONTENT-BEHIND-THE-CLOCK decision (2nd follow-up).
//   Observed on YouTube after both forward re-seats were deployed: audio (master) raced
//   ahead to ~40s while video presentation stalled near 26s (video buffered only to ~30s);
//   then YouTube re-appended from ~20s WITHOUT calling seek() (resetPtsForSeek logged 0
//   times; 401 audio 'backward jump 59.975 -> 19.994' events). Every newly decoded video
//   frame (~20s) is then ~20s behind the clock and discarded as late, the audio gate drops
//   all audio more than 1s behind the clock, the device clock stays frozen at 39.98s, and
//   presentedCount never moves again (decoded climbs ~400/s, presented flat at 797).
//   Both existing re-seats only move the clock FORWARD, so neither fires.
//   The fix: when fresh decoded video keeps arriving far BEHIND the clock (beyond the gap
//   bridge) and nothing has been presented for a grace period, re-seat the clock BACKWARD
//   onto the newest decoded arrival (and flush audio so it restarts on that timeline).
//   Must NOT fire for ordinary slightly-late frames, while presentation is still moving,
//   when nothing is arriving, or when the arrivals are within the bridge of the clock.

struct BehindClockInputs {
    double clockSec;            // published effective clock
    double displayedPts;        // video: last presented frame PTS (-1 if none)
    double newestDecodedPts;    // video: PTS of the most recent decoded arrival (-1 if none)
    double secondsSincePresent; // wall time since the last successful present
    double gapBridgeSec;        // kGapBridgeSec (3.5)
    double graceSec;            // kReseatGraceSec (2.0)
};

#if __has_include("pacing_logic.h")
  #include "pacing_logic.h"   // worker's fixed implementation (preferred)
  #define IMPL "worker"
#else
  // ---- REFERENCE model = the CURRENT (buggy) behavior, for the test to catch ----
  static double chooseEffectiveClock(const ClockInputs& in) {
      double clamp;
      if (in.displayedPts < 0) clamp = in.clockBase + in.warmupSec;
      else if (in.queueFrontPts >= 0 && in.queueFrontPts <= in.displayedPts + in.gapBridgeSec)
          clamp = in.queueFrontPts + in.presentLeadSec;
      else clamp = in.displayedPts + in.presentLeadSec;
      double c = in.rawClock > clamp ? clamp : in.rawClock;
      if (in.maxDecodedPts >= 0 && c > in.maxDecodedPts) c = in.maxDecodedPts;
      return c;
  }
  static bool pushFrameAccepts(double framePts, double clockSec) {
      return !(framePts > clockSec + 3.0);
  }
  // REFERENCE (current behavior): the audio-master path NEVER re-seats video — it
  // returns the audio position unconditionally. So this is always false, which is
  // exactly the bug the audioMaster case below catches.
  static bool audioMasterShouldReseatVideo(const AudioMasterInputs&) { return false; }
  // REFERENCE (current behavior): nothing ever moves the clock backward without a seek().
  static bool behindClockShouldReseatBackward(const BehindClockInputs&) { return false; }
  #define IMPL "reference(buggy)"
#endif

static int failures = 0;
static void check(bool cond, const char* name, const char* detail) {
    printf("  [%s] %s %s\n", cond ? "ok" : "FAIL", name, cond ? "" : detail);
    if (!cond) failures++;
}

int main() {
    printf("pacing_logic_test impl=%s\n", IMPL);

    // Case 1 — THE DEADLOCK (YouTube): displayed stranded far behind a healthy decoded
    // frontier after a discontinuity. clock must advance toward the frontier so pushFrame
    // accepts the queued frame and the present loop resumes.
    {
        ClockInputs in{ 3.5, 3.5 + 1.0 /*wall ran on*/, 3.0, 12.7, 14.9, 2.0, 3.5, 0.5 };
        double c = chooseEffectiveClock(in);
        check(c > 3.6, "deadlock: clock advances past the pin",
              "clock stayed pinned at displayed+0.5 (~3.5) -> frames cap-rejected forever");
        check(pushFrameAccepts(in.queueFrontPts, c), "deadlock: queue-front frame becomes acceptable",
              "clock too low: pushFrame still rejects the 12.7s queue front -> queue stays empty");
    }

    // Case 2 — NORMAL small gap: queueFront within the bridge of displayed. Keep current
    // behavior: clock tracks queueFront+lead, does NOT jump wildly.
    {
        ClockInputs in{ 5.0, 5.4, 5.0, 5.2, 9.0, 2.0, 3.5, 0.5 };
        double c = chooseEffectiveClock(in);
        check(c >= 5.0 && c <= 5.2 + 0.5 + 1e-6, "small-gap: clock tracks queue front",
              "small-gap clock should stay near queueFront+lead, not jump");
    }

    // Case 3 — NOTHING decoded near / no frontier to jump to: must NOT free-run.
    // Queue empty and decode frontier barely ahead of displayed -> clock holds near
    // displayed (stall so the source appends), never runs to rawClock.
    {
        ClockInputs in{ 5.0, 50.0 /*wall free-ran*/, 5.0, -1.0, 5.2, 2.0, 3.5, 0.5 };
        double c = chooseEffectiveClock(in);
        check(c <= 6.0, "no-frontier: clock does NOT free-run past decoded content",
              "clock ran far past the decode frontier with nothing to present");
    }

    // Case 4 — warmup: nothing shown yet, small decoded frontier -> bounded warmup only.
    {
        ClockInputs in{ 0.0, 100.0, -1.0, 0.1, 0.5, 2.0, 3.5, 0.5 };
        double c = chooseEffectiveClock(in);
        check(c <= 2.0 + 1e-6, "warmup: bounded to clockBase+warmup",
              "warmup clock exceeded the warmup window");
    }

    // ---- Audio-master follow-up (the YouTube freeze that survives the display-link fix) ----

    // Case 5 — AUDIO-MASTER DEADLOCK: audio is master but underrunning / not advancing
    // (its feed was stranded by the same discontinuity), while the VIDEO present pipeline
    // sits at displayed=3.0s with a healthy decoded video frontier at 14.0s (> bridge).
    // The video clock must be allowed to re-seat onto the video frontier; today the
    // audio-master path returns early and never does -> permanent freeze.
    {
        AudioMasterInputs in{ /*audioPos*/ 3.2, /*underrun*/ true, /*advancing*/ false,
                              /*displayed*/ 3.0, /*videoFrontier*/ 14.0, /*bridge*/ 3.5 };
        check(audioMasterShouldReseatVideo(in), "audio-master: re-seats video on a stranded gap",
              "audio is master and stalled, video frontier is 11s ahead -> must re-seat, but didn't");
    }

    // Case 6 — AUDIO ADVANCING: audio is master and making normal progress. Even if the
    // video frontier is far ahead (parser runs ahead of playback is NORMAL), do NOT
    // re-seat: audio stays master and video is paced to it.
    {
        AudioMasterInputs in{ /*audioPos*/ 8.0, /*underrun*/ false, /*advancing*/ true,
                              /*displayed*/ 7.8, /*videoFrontier*/ 20.0, /*bridge*/ 3.5 };
        check(!audioMasterShouldReseatVideo(in), "audio-master: no re-seat while audio advances",
              "audio advancing normally must keep mastering; re-seat would skip video ahead");
    }

    // Case 7 — NO VIDEO FRONTIER: audio master and stalled, but there is no decoded video
    // frontier beyond the bridge to jump to (frontier within the bridge of displayed).
    // Must NOT re-seat (nothing to re-seat onto; hold and let the source append).
    {
        AudioMasterInputs in{ /*audioPos*/ 5.0, /*underrun*/ true, /*advancing*/ false,
                              /*displayed*/ 5.0, /*videoFrontier*/ 6.0, /*bridge*/ 3.5 };
        check(!audioMasterShouldReseatVideo(in), "audio-master: no re-seat without a frontier",
              "video frontier within the bridge -> nothing to jump to; must hold");
    }

    // Case 8 — NO VIDEO FRONTIER AT ALL (-1): audio master, stalled, no decoded video
    // frontier known. Must NOT re-seat.
    {
        AudioMasterInputs in{ /*audioPos*/ 5.0, /*underrun*/ true, /*advancing*/ false,
                              /*displayed*/ 5.0, /*videoFrontier*/ -1.0, /*bridge*/ 3.5 };
        check(!audioMasterShouldReseatVideo(in), "audio-master: no re-seat with no frontier (-1)",
              "no decoded video frontier -> must hold");
    }

    // ---- Content behind the clock (backward refeed without seek) ----

    // Case 9 — THE OBSERVED FREEZE: clock 40.0, last present 26.5, newest decoded arrival
    // 20.3 (~20s behind), nothing presented for 5s. Must re-seat backward.
    {
        BehindClockInputs in{ 40.0, 26.5, 20.3, 5.0, 3.5, 2.0 };
        check(behindClockShouldReseatBackward(in), "behind-clock: re-seats backward on a stranded refeed",
              "fresh content ~20s behind a frozen clock, nothing presented for 5s -> must re-seat back");
    }

    // Case 10 — ordinary late frame: newest arrival 0.1s behind the clock, presenting
    // normally. Must NOT re-seat (late frames are simply dropped).
    {
        BehindClockInputs in{ 10.0, 9.95, 9.9, 0.05, 3.5, 2.0 };
        check(!behindClockShouldReseatBackward(in), "behind-clock: no re-seat for an ordinary late frame",
              "a frame slightly behind the clock is normal; must not rewind playback");
    }

    // Case 11 — far behind but presentation still moving (last present 0.1s ago): decode
    // catching up after a transient. Must NOT re-seat.
    {
        BehindClockInputs in{ 40.0, 39.9, 20.3, 0.1, 3.5, 2.0 };
        check(!behindClockShouldReseatBackward(in), "behind-clock: no re-seat while presentation moves",
              "frames are still being presented; the behind arrivals are stragglers, not a stall");
    }

    // Case 12 — nothing arriving (-1): stalled but no content to re-seat onto. Must NOT.
    {
        BehindClockInputs in{ 40.0, 26.5, -1.0, 5.0, 3.5, 2.0 };
        check(!behindClockShouldReseatBackward(in), "behind-clock: no re-seat with no arrivals",
              "no decoded content to jump to; hold and let the source append");
    }

    // Case 13 — behind, stalled, but within the bridge (2.5s < 3.5s): normal stall-wait
    // territory. Must NOT re-seat.
    {
        BehindClockInputs in{ 10.0, 9.0, 7.5, 5.0, 3.5, 2.0 };
        check(!behindClockShouldReseatBackward(in), "behind-clock: no re-seat within the bridge",
              "a gap inside the bridge is handled by the existing stall/hold logic");
    }

    // Case 14 — stalled only briefly (1.0s < grace 2.0s). Must NOT re-seat yet.
    {
        BehindClockInputs in{ 40.0, 26.5, 20.3, 1.0, 3.5, 2.0 };
        check(!behindClockShouldReseatBackward(in), "behind-clock: no re-seat before the grace window",
              "stall shorter than the grace window; the source may still catch up");
    }

    printf("%s: %d failures\n", failures ? "FAIL" : "PASS", failures);
    return failures ? 1 : 0;
}
