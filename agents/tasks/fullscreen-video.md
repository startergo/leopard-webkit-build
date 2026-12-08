# Task: fullscreen-video — direct OpenGL fullscreen video path (bypass Core Animation) on 10.6

Worktree sources_610/wt/fullscreen-video, branch ffmpeg/fullscreen-video (from main 3f4e3b41f1).
Build: WK_BROWSER_SOURCE_DIR=$PWD/sources_610/wt/fullscreen-video WK_BROWSER_BUILD_DIR=$PWD/build-610-fullscreen-video ./build_610.sh --no-dmg
  (first build is a full build, ~45 min; later ones are incremental).
Gate: WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/fullscreen-video --suite js --only "<N>-" --no-build
  (WEBPROBE_STDERR=1 keeps the browser's stderr in /tmp/webprobe-stderr-<page>.log). ALWAYS pass WK_TEST_HOST=macmini.
  The gate deploys frameworks to macmini:/tmp/wkgate/fw-<tree>; for manual runs use DYLD_FRAMEWORK_PATH/DYLD_LIBRARY_PATH
  pointing there, from /tmp/wkgate, with a range server: (python js/rangeserver.py 8657 &) and kill it afterwards.
Disk is tight (~16 GB free): do not create other build directories.

## Why (measured on the Mac mini: Macmini3,1, GeForce 9400M, 2 cores, 1920x1080 display)
Hardware H.264 decode (VDA) keeps up in fullscreen (YouTube 720p60: 60 frames/s handed to the present pipeline, queue
full), but the picture is only redrawn ~32 times/s on YouTube in fullscreen. All three Core Animation driving modes were
tried (see FFmpegCAGLPresentPipeline.mm history): asynchronous CAOpenGLLayer (main-thread bound on 10.6: 22-38 redraws/s),
synchronous with setNeedsDisplay on the main thread (same), synchronous with an explicit CATransaction commit from the
display-link thread (current main: ~45/s with a simulated busy page, ~32/s on real YouTube, draw call 5 ms). The cost is
Core Animation + WindowServer compositing the whole page at 1920x1080 plus main-thread contention, which WebKit cannot
avoid while the video is a layer inside the page. QuickTime Player / VLC on this machine get smooth fullscreen by drawing
straight to a fullscreen OpenGL surface synchronised to the display refresh.

## Goal
When an HTML <video> is in element fullscreen (WebFullScreenController, Source/WebKitLegacy/mac/WebView/
WebFullScreenController.mm) and the GPU present pipeline (FFmpegCAGLPresentPipeline) is in use, show the video through a
dedicated OpenGL path instead of the CAOpenGLLayer:
1. A fullscreen NSWindow (or a child window/NSOpenGLView covering the fullscreen window's content) with its own
   NSOpenGLContext: double buffered, accelerated, NSOpenGLCPSwapInterval = 1 (vsync). Prefer a design that keeps the
   existing fullscreen window and its controls logic; the video surface goes on top while playing.
2. Draw on a dedicated render thread (not the main thread, not CA): per display refresh, take the newest frame from
   the pipeline's decoded queue (same pacing/clock as pullAndPresentToLayer), draw it with the SAME shader/colour code
   as FFmpegCAGLRenderer (2vuy IOSurface via CGLTexImageIOSurface2D for VDA frames, Y/U/V or NV12 planes for software
   frames, BT.601/709, limited/full range, letterboxing), flushBuffer. Factor the renderer so both paths share it —
   do not duplicate the shader. The GL context must be locked (CGLLockContext) around drawing and resizing.
3. Frame accounting unchanged: presented/dropped counts, currentTime, A/V sync, the [late-drop]/[ref-only] logic in
   FFmpegDemuxer::pumpVideo, getVideoPlaybackQuality all keep working.
4. Switch in on fullscreen enter (after WebFullScreenController finishes its enter animation) and back to the
   CAOpenGLLayer on exit (before the exit animation), with no black flash longer than one or two frames and no frame
   leaks. The layer path must keep working after exit (windowed playback continues smoothly).
5. Mouse movement / keyboard: Esc must still exit fullscreen; a mouse move or click should reveal the page's controls
   (simplest acceptable: hide the direct surface while the mouse moves, show it again ~2 s after it stops; report what
   you chose). Do not swallow keyboard events the page needs (space = pause on YouTube).
6. Escape hatch: defaults write <app id> WebKitDirectFullscreenVideo -bool NO and env LEOPARD_DIRECT_FULLSCREEN=0.
   Log once which path fullscreen uses and why.
7. Encrypted (Widevine) video decoded by the CDM is software frames: it should work through the same path (planes).

## Known 10.6 pitfalls (from this project)
- CoreAnimation can replace a layer's CGL context at the SAME address: never key GL object lifetime on a context pointer
  alone (see forgetGLContext in FFmpegCAGLPresentPipeline.mm).
- A CA commit from a non-main thread racing the main thread's fullscreen re-hosting crashed in CAImageQueueDeleteBuffer.
  WebFullScreenController posts "LeopardVideoLayerTreeChanging" (userInfo seconds) around transitions; reuse it.
- The 9400M runs ONE hardware decode session; the GPU shares main memory with the CPU: avoid extra full-screen passes
  (no intermediate FBO copies; draw the quad once, glClear only the letterbox bars).
- OpenGL 2.1 / GLSL 1.20 only. Every Objective-C method must exist on 10.6 (check 10.6 SDK availability macros;
  patches-610/overlay/leopard_selector_compat.m is a fallback layer, do not rely on it for new code). No C++20,
  WTF::Optional. No thread_local.
- webprobe test harness: source tools/webprobe/webprobe.m; build it with
    clang -arch x86_64 -mmacosx-version-min=10.6 -isysroot sdk/MacOSX-SDKs/MacOSX10.6.sdk -o tests/offline/webcore/webprobe tools/webprobe/webprobe.m -framework Cocoa -framework WebKit
  (the gate copies it to the Mac mini). Env: WEBPROBE_SHOW=1, WEBPROBE_ACTIVATE=1 (regular frontmost app),
  WEBPROBE_CLICK="<s> <x> <y>" (a real click = user gesture, so a page click handler can call webkitRequestFullscreen),
  WEBPROBE_SCREEN=1. tests/offline/webcore/js/fs-perf.html?v=<media/gpu clip>&secs=N&fs=1&busy=<ms per 50ms
  main-thread load>&exitAt=<s> enters fullscreen on the click. Clips (gitignored, generate with ffmpeg testsrc2 + sine
  audio if missing): perf720p60-a.mp4 (1280x720 60 fps Main, 3 Mbit/s, AAC), perf1080p60-5m-a.mp4 (1920x1080 60 fps
  High, 5 Mbit/s, AAC).
  NOTE: getVideoPlaybackQuality().totalVideoFrames counts skipped frames too: it is NOT the redraw rate. Count real
  draws (add a timing log like "CAGL timing: 300 draws in Xs" for the new path).
  Leaving fullscreen by script (exitAt) currently throws in -[WebView becomeFirstResponder] inside webprobe
  (NSWindow _oldFirstResponderBeforeBecoming): investigate whether that also affects WebKit.app (YouTube's exit button
  uses script); fix it if it is ours.

## Acceptance (all required, numbers in the report)
- Real redraws/s in fullscreen on the Mac mini (count your own draw/flush calls over >= 10 s, after the transition):
  720p60 clip >= 58/s with busy=0 and >= 55/s with busy=30; 1080p60-5m clip: report it (decoder-bound).
  Compare with the current CAOpenGLLayer path (same runs, LEOPARD_DIRECT_FULLSCREEN=0).
- Screenshots during fullscreen (screencapture -x -m on the Mac mini, then delete them there) show the right picture:
  colour bars from media/gpu/bars709-high.mp4 within 8 per channel of the windowed GPU path (tests/offline/
  gpu-colour-check.sh shows how), for both a VDA and a software-decoded (LEOPARD_SOFTWARE_DECODE=1) run.
- Enter/exit fullscreen 10 times in a row (one process) with no crash, no black picture after exit, windowed playback
  continuing at full rate afterwards.
- Full --suite js on macmini: no new FAILs vs main (known flakes 85/93/94/96/99/102). Pages 116-118 PASS 3x.
  YouTube must NEVER regress.

## Hard constraints
NEVER run lsof on macmini (kernel panic). The user works on the Mac mini: no Safari/tabs/apps there; WEBPROBE_SHOW=1
only for short timed runs; WebKit.app must not be running when you test hardware decode (one session) — if it is, wait.
Commit by explicit path; never --clean with uncommitted work. Write your final report to agent_report.md in the worktree.
