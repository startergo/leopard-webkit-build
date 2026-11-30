Work is committed on `ffmpeg/pacing-audio` (3 commits, all files inside `Source/WebCore/platform/graphics/ffmpeg/`). Final report:

## Mechanism

The audio‑master branch of `computeAndCacheEffectiveClock` returned the device position *before* any present clamp / re‑seat, so the video pipeline was invisible to the master clock. Now, on every vsync where audio is master, the player additionally asks the **same** pure stranded‑test the display‑link fix uses — but gated on "audio is not making progress". If the video present pipeline is stranded beyond `kGapBridgeSec` from a healthy decoded video frontier **and** audio is stalled (underrun *or* a position that has not moved since the previous tick), the video clock re‑seats onto that frontier (grace window, floor, 30 s cap identical to the wall‑clock re‑seat), the pacing demuxers jump with it, and the audio renderer is re‑anchored. If audio *is* advancing, nothing changes — audio keeps mastering.

## Exact changes

**1. `pacing_logic.h` — new pure helper (global namespace, no WebCore/WTF/FFmpeg includes)**
- `template<typename Inputs> bool audioMasterShouldReseatVideo(const Inputs&)`: `false` if `audioPosSec < 0` (no audio clock ⇒ not master); `audioStalled = audioUnderrun || !audioAdvancing`; `false` if not stalled; `false` if `displayedPts < 0 || videoFrontierPts < 0`; else `videoFrontierPts > displayedPts + gapBridgeSec`. Generic over the struct for the same reason `chooseEffectiveClock` is (the test declares `struct AudioMasterInputs` *before* including the header, so defining that name here would be a redefinition error).
- Header doc: added the audio‑master caller to the "Shared by" list and a "THE AUDIO‑MASTER HOLE" section.

**2. `MediaPlayerPrivateFFmpeg.cpp`**
- Anonymous namespace next to `PacingClockInputs`: new `struct PacingAudioMasterInputs` (field‑for‑field mirror of the test's `AudioMasterInputs`) and the tuning constants hoisted to file scope (`kPresentLeadSec/kGapBridgeSec/kWarmupSec/kReseatGraceSec`) — the four function‑local `static constexpr` in `computeAndCacheEffectiveClock` were removed so both paths share one definition.
- **New** `double MediaPlayerPrivateFFmpeg::reseatVideoForStalledAudioMaster(double audioPos)` (display‑link thread, under `m_presentLock`, single caller):
  - `audioAdvancing = m_lastAudioMasterPosSec >= 0 && audioPos > m_lastAudioMasterPosSec + 0.002`; the baseline is refreshed on **every** tick, re‑seat or not.
  - Builds the same `PacingClockInputs`, voids/uses `m_reseatFloorPts` via `presentAnchorPts`, and takes the decoded frontier from `hasHealthyFrontierBeyondBridge(inputs, rejectedFramePts, m_reseatFloorPts, &frontier)` — so "stranded" means exactly what the wall‑clock path means by it (the rejected‑frame evidence `m_lastRejectedFramePts` is reused verbatim).
  - Grace: resets `m_reseatSince` when not stranded (so advancing audio can never accumulate a re‑seat), arms it on the first stranded tick, fires only after `kReseatGraceSec`.
  - Jump target = frontier, capped at `previousClock + 30 s`, then the identical re‑anchor: `m_clockBase/m_clockAnchor/m_clockStalled/m_stallFreezePos/m_reseatSince/m_reseatFloorPts`, `setMaxDecodedPts(clock)`, `m_effectiveClockSec`, `pushClockToPacingDemuxers(clock)`.
  - Rate‑limited log `[FFmpeg MSE] pacing AUDIO-RESEAT [n]: audio=… advancing=… underrun=… displayed=… anchor=… queueFront=… rejected=… maxPts=… -> clock=…`.
  - Audio re‑anchor = **`m_audioRenderer->flush()`**, not `shiftClock()` (see below), then `m_lastAudioMasterPosSec = -1`.
- Call site, first statement inside `if (audioPos >= 0 && !drainedAtEnd)`: `if ((reseated = reseatVideoForStalledAudioMaster(audioPos)) >= 0) return reseated;` — everything else (slack/hold, `drainedAtEnd`, the wall path) is byte‑for‑byte unchanged.
- `play()` and `seek()`: reset `m_lastAudioMasterPosSec = -1` (both invalidate the renderer's clock) next to the existing `m_reseatSince`/`m_reseatFloorPts` resets.

**3. `MediaPlayerPrivateFFmpeg.h`** — declares `reseatVideoForStalledAudioMaster(double)` and `double m_lastAudioMasterPosSec { -1 }` (both under `m_presentLock`), with the threading contract documented.

**4. `FFmpegAudioRenderer.{h,mm}`** — doc only: `shiftClock()` is for sub‑perceptual shifts only; the file header now cites the two GStreamer behaviours reused (`GST_MESSAGE_CLOCK_LOST`, `doSeek(GST_SEEK_FLAG_FLUSH)`).

## Why `flush()` and not `shiftClock(delta)` for the audio re‑anchor

`shiftClock()` adds a **permanent** `m_clockOffsetSec` that every later render anchor re‑applies (`m_clockPts = firstPts - latency + offset`). An 11 s shift would therefore mis‑map *all* subsequent audio by 11 s, and the stale `m_lastEndPts` would make the next appended chunk **silence‑bridge the whole gap** (`gap > kGapFillSec` ⇒ `silenceFrames` capped only by ring space). `flush()` is GStreamer's flushing‑seek model for an MSE discontinuity: drop the stranded PCM (which belongs to the abandoned timeline; the ring is dry by construction when the position is frozen), reset `m_lastEndPts` so the next chunk starts the new timeline **at** the re‑seated position, and invalidate the device clock so the re‑seated wall anchor masters until new audio re‑anchors the renderer in agreement. Stale coded audio is then dropped by `audioPumpGate` on its own (it compares against the just‑published clock); the demuxers' coded‑audio FIFOs are deliberately **not** flushed there — that needs `m_audioPumpLock`, which the pump holds while it waits for `m_presentLock`, so taking it from the display thread would invert the documented lock order and deadlock (noted in the code).

## Why it cannot fire while audio advances

`audioMasterShouldReseatVideo` returns `false` unless `audioUnderrun || !audioAdvancing`. `audioAdvancing` is computed from two **consecutive** raw device positions (before the existing slack/hold adjustment), and a non‑advancing valid position is exactly `FFmpegAudioRenderer::playbackPosition()`'s freeze at `m_clockFreezeAt`. Also, the frontier condition itself protects normal playback: the frontier must be > 3.5 s ahead of the video anchor, and in healthy playback the queue front sits within a frame or two of the display. The grace timer is additionally reset on any tick where audio advances.

## Offline gate (all 8 cases, run from the worktree root)

```
$ ../../../tests/offline/run-pacing-test.sh .
using worker pacing_logic.h
pacing_logic_test impl=worker
  [ok] deadlock: clock advances past the pin
  [ok] deadlock: queue-front frame becomes acceptable
  [ok] small-gap: clock tracks queue front
  [ok] no-frontier: clock does NOT free-run past decoded content
  [ok] warmup: bounded to clockBase+warmup
  [ok] audio-master: re-seats video on a stranded gap
  [ok] audio-master: no re-seat while audio advances
  [ok] audio-master: no re-seat without a frontier
  [ok] audio-master: no re-seat with no frontier (-1)
PASS: 0 failures
```

Extra static check I could do: I extracted the new function body verbatim into a throwaway TU with stub WebCore types and ran `clang++ -std=c++17 -fsyntax-only -Wall` → clean (no errors, no warnings), which also validated the `WTFLogAlways` format string against its 10 arguments. Scratch files were deleted; the tree is clean.

## MANUAL items outside my writable area

**None.** No file outside `Source/WebCore/platform/graphics/ffmpeg/` needed a change. (Note for the supervisor: `tests/offline/pacing_logic_test.cpp` was **not** modified — the contract was implemented as specified.)

## Needs supervisor build + YouTube verification (I could not build or run)

1. **Compile** of `MediaPlayerPrivateFFmpeg.cpp/.h` and `FFmpegAudioRenderer.h/.mm` (the body itself is syntax/type‑checked in isolation; what I could not check is the surrounding WebCore TU — `MonotonicTime`'s `operator bool` / default ctor are used exactly as the pre‑existing wall‑clock path uses them, `setMaxDecodedPts`/`pushClockToPacingDemuxers`/`hasHealthyFrontierBeyondBridge`/`presentAnchorPts`/`audioMasterShouldReseatVideo` signatures all read from the headers/source).
2. **YouTube (audio+video) run** — expect in the log, where previously `RE-SEAT=0`: `pacing AUDIO-RESEAT [n]: audio≈3.x advancing=0 underrun=1 displayed≈3 anchor≈3 queueFront/rejected≈14 -> clock≈14`, then the picture resumes near the frontier, `UNCONSUMED-ALARM` stops climbing, and audio re‑anchors (renderer re‑logs its open/start; audio becomes master again at the new position). If the audio renderer re‑anchors and immediately drags the clock back below the frontier, the next thing to look at is the audio PTS of the first post‑discontinuity chunk.
3. **A/V sync after a re‑seat**: there is a deliberate one‑off audible discontinuity (the stranded audio is dropped and playback resumes at the video frontier) — the alternative is the permanent freeze. Confirm the new audio content lands in sync (video presented ≈ what is heard); if audio consistently arrives *behind* the re‑seated video, the frontier cap/grace may need tuning, not the rule.
4. **No spurious re‑seats in the single‑clip (video‑only) case**: the wall path is unchanged (constants moved to file scope, same values) — the first 4 gate cases plus the already‑verified single‑clip behaviour should be identical. Watch for any `AUDIO-RESEAT` lines during normal playback with advancing audio; there should be none.
