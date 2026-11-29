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

    printf("%s: %d failures\n", failures ? "FAIL" : "PASS", failures);
    return failures ? 1 : 0;
}
