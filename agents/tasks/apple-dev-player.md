# Task: apple-dev-player — why Apple's developer.apple.com video player never starts MSE playback

Worktree sources_610/wt/apple-dev-player, branch ffmpeg/apple-dev-player (from main 421d0a86c8).
WRITABLE AREA: Source/WebCore/ and Source/WebKitLegacy/ (fixes), tools/ is NOT yours (outside the worktree anyway).
You cannot build the browser. The supervisor builds and tests your branch. Your main job is DIAGNOSIS with evidence; a
fix in the writable area is welcome when the evidence supports it.

## Symptom (reproduced by the supervisor on the 10.6 Mac mini, current main build)
https://developer.apple.com/videos/play/tech-talks/111456/ (and WWDC session pages, e.g. /videos/play/wwdc2026/210/):
- The page first gives the <video> the HLS playlist (our native HLS loads cmaf.m3u8), then immediately releases it and
  switches to MediaSource (blob: URL). MediaSource fires sourceopen and stays "open" with 0 SourceBuffers forever.
- Before that it downloads (XHR, all succeed) the master cmaf.m3u8, the avc 1080p and aac media playlists, the
  subtitles playlist, AND the first init + media segments (.cmfv/.cmfa). It never calls addSourceBuffer. No JS error,
  no unhandled rejection, no console message, no worker error event. video.readyState 0, paused.
- MediaSource.isTypeSupported answers: avc1.* true, hvc1.* false (as of main), mp4a.40.2 true, "audio/mpeg" false,
  audio/mp4 mp3/ac-3/ec-3 true. A Worker is created from a blob: URL (likely the transmux/parse worker).
- The hls.js demo (https://hlsjs.video-dev.org/demo/) plays Apple's fMP4 example stream fine in the same build, so
  generic MSE/HLS works. Something specific to Apple's player stops it after the first segments arrive.

## How to investigate
1. Download and read the player JavaScript: fetch the page HTML with curl on THIS Mac (the build Mac has normal
   network; the 10.6 Mac mini's curl cannot do modern TLS), find its <script> bundles, download them into
   /tmp/apple-player/ (not into the worktree), pretty-print (python, or `npx prettier` if available) and read the code
   path from "segment downloaded" to "addSourceBuffer" / "create SourceBuffer": what must be true (feature checks,
   codec/MIME string it builds, ManagedMediaSource, MediaSource.canConstructInDedicatedWorker, SourceBuffer.changeType,
   VideoPlaybackQuality, requestVideoFrameCallback, TextDecoder/TextEncoder, structuredClone, Worker messages,
   transferables, crypto.subtle, BigInt, etc.). Look for silent early returns and swallowed promise rejections.
2. Test hypotheses in the real build on the Mac mini with the headless test app (no window on screen):
     ssh macmini 'cd /tmp/wkgate && WEBPROBE_PRELUDE=/tmp/<your-prelude>.js DYLD_FRAMEWORK_PATH=/tmp/wkgate/fw-main \
       DYLD_LIBRARY_PATH=/tmp/wkgate/fw-main perl -e "alarm 50; exec @ARGV" ./webprobe "<url>" "window.__out" 40'
   The prelude is injected at document start into every frame (page world). A ready-made tracer is in the main repo at
   tools/webprobe/prelude-mse-trace.js (MediaSource/addSourceBuffer/isTypeSupported/XHR/fetch/Worker hooks; after 8 s
   it calls video.play(); at 22 s it sets window.__out to JSON). Copy it to the Mac mini (scp to macmini:/tmp/) and
   extend it: e.g. hook Worker.prototype.postMessage / onmessage to see what the worker returns, wrap the player's own
   functions once you know their names, feature-test candidate APIs (typeof X, 'x' in proto) and report them.
   The webprobe binary also prints the page's console messages to stderr ("console: ...").
3. Find the exact failing check / missing API / thrown-and-swallowed error, with evidence (prelude output).
4. If the cause is a missing or wrong web API in WebCore/WebKitLegacy that we can reasonably add or fix, implement it in
   the writable area (10.6 toolchain: no C++20, WTF::Optional, Objective-C methods must exist on 10.6) and say exactly
   how the supervisor should verify it. If the fix is a site-specific quirk (Source/WebCore/page/Quirks.cpp has
   examples), that is acceptable too, scoped to developer.apple.com.

## Hard constraints
The user works on the Mac mini: NEVER use WEBPROBE_SHOW there, never open Safari/WebKit.app or other apps, NEVER run
lsof on the Mac mini (kernel panic). Do not touch /tmp/wkgate/fw-* (the supervisor's deployed frameworks) except to
read/run them. Commit by explicit path. Write your final report to agent_report.md in the worktree (replacing the old
one there): root cause with evidence, the fix (files + functions) or the precise change needed, and verification steps.
