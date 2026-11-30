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

// clampClockToBuffered / bufferedContains: the BUFFERED-RANGE CONTRACT (3rd follow-up).
//   Observed on YouTube with both forward re-seats deployed: the page saw
//   video.buffered=[0.00-0.27 4.03-43.83 45.30-66.23] while currentTime=76.9, readyState=1,
//   'buffer health 0' in Stats for nerds. Our clock is driven by what OUR byte-ring demuxer
//   parsed, not by WebCore's SourceBuffer sample map (which honours YouTube's remove()/
//   eviction and is what the page sees), so the clock ran ~10s past the end of everything
//   buffered. YouTube then re-appended endlessly (512MB fed for ~80s of video), the demuxer
//   re-parsed old windows, the live edge starved, video froze at ~45s, and YouTube rebuilt
//   the MediaSource. A real MSE player can never advance currentTime past the end of the
//   buffered range that contains it: it holds there (readyState HAVE_CURRENT_DATA, 'waiting')
//   and the page appends (or seeks over a gap). Every clock path (wall, audio master, both
//   re-seats) must respect that; a re-seat target must lie inside a buffered range.
//   prevClock = last published clock; proposed = what the clock logic wants this tick.
//   Rule: if prevClock is inside a range, result = min(proposed, range.end). If prevClock is
//   NOT inside a range (sitting at an end or in a gap): jump to the next range's start if it
//   begins within gapJumpSec of prevClock, else hold at prevClock. No ranges => hold.

struct BufferedRange { double start; double end; };

// shouldDeferSampleHandoff / videoPumpDecision: PARSE-DECODE DECOUPLING (4th follow-up).
//   With the buffered clamp deployed, YouTube plays ~3s then holds forever. Instrumented run:
//   WebCore drops nothing (0 append-window / need-RAP / discontinuity drops), but we never hand it
//   the samples: audio SB holds [0-6.23] = clock 1.23 + kDeferredWindowSeconds (5s) with 34,057
//   parsed audio samples parked in m_deferredSamples; video SB holds [0-3.23] (97 samples) because
//   video is parsed AND decoded AND presented in one demuxer loop, and the present cap (+3s) makes
//   each far frame wait up to 500ms, so parsing (and the WebCore hand-off) crawls just ahead of the
//   clock. The page-visible buffered range therefore follows the clock, the clock is (correctly)
//   clamped to it, and nothing advances. Real MSE: parse promptly, put EVERY sample in the sample
//   map, decode as a separate paced consumer.
//   shouldDeferSampleHandoff must always be false. videoPumpDecision is the paced decode gate for a
//   compressed-packet FIFO (mirror of audioPumpGate): Drop if the head is more than staleSec behind
//   the clock; Wait if it is more than leadSec ahead of the clock or the decoded-frame queue is full;
//   else Decode.

enum class VideoPumpDecision { Decode, Wait, Drop };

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
  // REFERENCE (current behavior): the clock ignores the element-visible buffered ranges.
  template<typename R> static double clampClockToBuffered(double, double proposed, const R*, unsigned, double) { return proposed; }
  template<typename R> static bool bufferedContains(const R*, unsigned, double) { return true; }
  // REFERENCE (current behavior): samples > clock+5s are withheld from WebCore; video decode is
  // inline (no gate: every packet is decoded as soon as it is parsed).
  static bool shouldDeferSampleHandoff(double samplePts, double clockSec) { return clockSec >= 0 && samplePts > clockSec + 5.0; }
  template<typename D> static D videoPumpDecision(double, double, unsigned, unsigned, double, double) { return D::Decode; }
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

    // ---- Buffered-range contract (clock must stay inside what the page sees) ----
    {
        const BufferedRange yt[] = { {0.00, 0.27}, {4.03, 43.83}, {45.30, 66.23} };
        const unsigned n = 3;
        const double gapJump = 0.5;

        // Case 15 — THE OBSERVED RUN-AWAY: clock about to pass the end of the last range.
        double c15 = clampClockToBuffered(66.0, 66.5, yt, n, gapJump);
        check(std::fabs(c15 - 66.23) < 1e-6, "buffered: clock holds at the end of its range",
              "clock advanced past the end of the buffered range containing it (page sees currentTime outside buffered)");

        // Case 16 — normal playback inside a range: unchanged.
        double c16 = clampClockToBuffered(20.0, 20.02, yt, n, gapJump);
        check(std::fabs(c16 - 20.02) < 1e-6, "buffered: normal advance inside a range is unchanged",
              "clamp altered a clock that was well inside a buffered range");

        // Case 17 — start of stream inside the first (tiny) range: unchanged.
        double c17 = clampClockToBuffered(0.0, 0.02, yt, n, gapJump);
        check(std::fabs(c17 - 0.02) < 1e-6, "buffered: advance inside the first range is unchanged",
              "clamp altered a clock inside [0, 0.27]");

        // Case 18 — large gap (43.83 -> 45.30, 1.47s > 0.5): hold at the range end; the page
        // (YouTube's player) seeks over it, and seek() handles that.
        double c18 = clampClockToBuffered(43.83, 43.9, yt, n, gapJump);
        check(std::fabs(c18 - 43.83) < 1e-6, "buffered: holds at a large gap (page seeks over it)",
              "clock crossed a large unbuffered gap on its own");

        // Case 19 — small gap (0.17s <= 0.5): jump to the next range start.
        const BufferedRange small[] = { {4.03, 43.83}, {44.00, 66.23} };
        double c19 = clampClockToBuffered(43.83, 43.9, small, 2, gapJump);
        check(c19 >= 44.0 - 1e-6 && c19 <= 66.23, "buffered: jumps a small gap to the next range",
              "clock stuck at a sub-0.5s gap that should be jumped");

        // Case 20 — no ranges at all: hold (never advance into nothing).
        double c20 = clampClockToBuffered(10.0, 10.5, yt, 0, gapJump);
        check(c20 <= 10.0 + 1e-6, "buffered: no ranges -> hold",
              "clock advanced with nothing buffered");

        // Case 21 — re-seat targets must be inside a buffered range.
        check(!bufferedContains(yt, n, 70.0), "buffered: re-seat target outside ranges is rejected",
              "a re-seat target past the buffered end was accepted");
        check(!bufferedContains(yt, n, 44.5), "buffered: re-seat target in a gap is rejected",
              "a re-seat target inside an unbuffered gap was accepted");
        check(bufferedContains(yt, n, 50.0), "buffered: re-seat target inside a range is accepted",
              "a valid in-range re-seat target was rejected");
    }

    // ---- Parse/decode decoupling ----
    {
        // Case 22 — hand every parsed sample to WebCore immediately, near or far.
        check(!shouldDeferSampleHandoff(57.355, 1.231), "handoff: far-future sample is NOT deferred",
              "a parsed sample 56s ahead was withheld from WebCore (page-visible buffered then follows the clock)");
        check(!shouldDeferSampleHandoff(1.3, 1.231), "handoff: near sample is NOT deferred",
              "a parsed sample near the clock was withheld");

        const double lead = 2.0, stale = 0.5; const unsigned cap = 8;
        // Case 23 — head just ahead of the clock, room in the queue: decode.
        check(videoPumpDecision<VideoPumpDecision>(1.5, 1.23, 2, cap, lead, stale) == VideoPumpDecision::Decode,
              "video pump: decode a packet just ahead of the clock", "should decode");
        // Case 24 — head far ahead (beyond lead): wait (stay compressed in the FIFO).
        check(videoPumpDecision<VideoPumpDecision>(5.0, 1.23, 2, cap, lead, stale) == VideoPumpDecision::Wait,
              "video pump: wait on a packet beyond the decode lead", "far-ahead packets must stay compressed, not be decoded and dropped");
        // Case 25 — head well behind the clock: drop undecoded.
        check(videoPumpDecision<VideoPumpDecision>(0.5, 1.23, 2, cap, lead, stale) == VideoPumpDecision::Drop,
              "video pump: drop a packet far behind the clock", "stale packets must be dropped undecoded");
        // Case 26 — decoded-frame queue full: wait even if the head is due.
        check(videoPumpDecision<VideoPumpDecision>(1.4, 1.23, cap, cap, lead, stale) == VideoPumpDecision::Wait,
              "video pump: wait while the decoded queue is full", "must not decode into a full present queue");
        // Case 27 — head slightly behind (within staleSec): still decode.
        check(videoPumpDecision<VideoPumpDecision>(1.1, 1.23, 2, cap, lead, stale) == VideoPumpDecision::Decode,
              "video pump: decode a packet slightly behind the clock", "a slightly late packet should still be decoded");
    }

    printf("%s: %d failures\n", failures ? "FAIL" : "PASS", failures);
    return failures ? 1 : 0;
}
