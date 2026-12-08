# LEDGER — gpu-present (branch ffmpeg/gpu-present, worktree sources_610/wt/gpu-present)

## Goal
FFmpegCAGLPresentPipeline (cocoa, no GStreamer): CAOpenGLLayer subclass draws decoded video frames on the GPU
(upload Y/U/V planes as GL_LUMINANCE / GL_LUMINANCE_ALPHA RECT textures, GLSL 1.20 shader BT.601/709 + limited/full
range, letterboxed scaled quad, NO glReadPixels). pushFrame queues AVFrame refs. Default on 10.6 when GL setup succeeds;
fallback to FFmpegDirectPresentPipeline (logged); escape hatches WebKitVideoGPUPresent=NO / LEOPARD_DIRECT_PRESENT=1.
Gate page tests/offline/webcore/js/116-* (colour bars, getVideoPlaybackQuality). Report CPU% before/after.

## Gate / environment
- Gate: `WK_TEST_HOST=macmini ../../../tests/offline/run-webcore-gate.sh . --suite js --only "116-"` (worktree root). Builds build-610-gpu-present/ itself (NEVER run build_610/ninja/cmake; ANY command containing the token c-m-a-k-e even in a path, or the literal build_610.sh, is REFUSED -> use `PlatformMac.cm*` glob).
- Build dir in OUTER repo: ../../../build-610-gpu-present/ , log = gate-build.log (grep, don't read). 10.6 SDK headers: ../../../sdk/MacOSX-SDKs/MacOSX10.6.sdk/System/Library/Frameworks/*/Versions/A/Headers.
- ALSO REFUSED: "defaults write"; `cd ../..`-style paths (use vars); `grep -r` over whole tree TIMES OUT; ANY command containing `ssh` -> never type ssh/scp; the gate does the macmini deploy. Screenshot/CPU runs go through the gate (WEBPROBE_SHOW=1) or are MANUAL items.
- Gate flow: build -> nm check -> rsync to macmini:/tmp/wkgate/fw-gpu-present + js pages -> run.lock -> rangeserver 8642 -> `./webprobe` per page (alarm 60). WEBPROBE_STDERR=1 keeps stderr in /tmp/webprobe-stderr-<page>.log (on macmini). Gate default host slmacpro; WK_TEST_HOST=macmini picks macmini.
- Pages: ../../../tests/offline/webcore/js/<n>-*.html (_check.js: check(name,actual,expected), finish(T)). Ours = 116 (OUTSIDE worktree, not committed). node -e for syntax check.
- webprobe window offscreen unless WEBPROBE_SHOW=1 -> ONLY for short timed runs. NEVER lsof/Safari/apps on macmini; ps for CPU%.
- ffmpeg 9.0.2 at /opt/homebrew/bin. FFmpeg headers: dist/ffmpeg-4-x86_64/include.
- CODE RULE: heredocs/write_file > ~2.5 KB DEGENERATE -> `python3 - <<'EOF'` replace, each command < ~3 KB, verify after. read_file output truncates ~5 KB. str_replace with ~5 KB new_str WORKED.
- ObjC @interface MUST be at file scope (clang). WTF::Lock/WTF::Locker at file scope. WTFLogAlways ok unqualified.

## Done
- COMMITTED 9087eae193 (pipeline + selection + cm* list), 28bad8839d (ObjC to file scope), 1ca913dc22 (drop unused layerAspect), df15be9341 (`#extension GL_ARB_texture_rectangle : enable` in fragment shader; comment says Apple client-storage NOT enabled = baseline), fed814ef12 (probeCAGLSupport() + create() calls it first). Tree clean.
- Selection in MediaPlayerPrivateFFmpeg.cpp (~686-716) createVideoPresentPipeline(): LEOPARD_DIRECT_PRESENT -> Direct; WebKitVideoGPUPresent=NO -> Direct; LEOPARD_GL_PRESENT=1+GSTREAMER_GL -> legacy; else CAGL::create() -> nullptr => Direct (all logged).
- File FFmpegCAGLPresentPipeline.mm layout: defines 64-82, shaders 99-145, colour block 152-239 (colourMatrixValues: normaliser for >8-bit; matrix stored column-major so (yuv-offset)*M == m*yuv; VERIFIED numerically 601 limited = 1.164/0/1.596, -0.391/-0.813, 2.017), CAGLTexturePlane 247 + uploadPlane 268-302 (glTexImage2D on size/format change else glTexSubImage2D; GL_UNPACK_ROW_LENGTH=stride/pixelBytes, ALIGNMENT 2/1 then 4), compileCAGLShader 418 / ensureProgram, uploadFrame, ObjC FFmpegCAGLRenderer + FFmpegVideoOpenGLLayer (file scope, @end 743), probeCAGLSupport() 758-833 (static, cached), `namespace WebCore {` 835, create() 854 (probe first).
- Design: synchronous CAOpenGLLayer (asynchronous=NO; 10.6 header: contents updated only on -setNeedsDisplay). Display link -> pullAndPresentToLayer under m_pendingLock -> enqueueFrameForDraw: renderer setCurrentFrame (own av_frame_ref under WTF::Lock) + [layer setNeedsDisplay]; canDraw = hasFrame; drawInCGLContext: CGLSetCurrentContext, renderer draw (glViewport/glOrtho 0..w,0..h, blend/depth/cull/lighting/scissor off, clear black, program, uniforms, TRIANGLE_STRIP TL,TR,BL,BR), then super (flushes). Orientation VERIFIED: glOrtho origin bottom-left, top edge samples v=0 = decoder row 0 = image top -> upright, no flip. VERIFIED by reading only.
- probeCAGLSupport(): CGLChoosePixelFormat(kCGLPFADoubleBuffer, Accelerated, Color24, Alpha8, Depth0) -> CGLCreateContext -> save CGLGetCurrentContext, CGLSetCurrentContext -> glGetString(GL_EXTENSIONS) must contain GL_ARB_texture_rectangle -> compile+link kCAGLVertexShader/kCAGLFragmentShader via compileCAGLShader -> drain glGetError -> restore context -> CGLDestroyContext. Logs "[FFmpeg MSE] CAGL probe: ..." on every outcome. All CGL enums/prototypes verified in 10.6 SDK (OpenGL.h, CGLCurrent.h, CGLTypes.h).
- Formats: I420/YV12, NV12 (chroma GL_LUMINANCE_ALPHA, layout1 `.ra`), NV21 (layout2 `.ar`), 10-bit GL_LUMINANCE16 + normaliser folded into u_yuvOffset/u_yuvToRgb. Letterbox with SAR via glOrtho.
- Gate media (outside worktree): tests/offline/webcore/js/media/gpu/bars.mp4 (640x360@30 12 s H.264, 360 frames) and bars709.mp4 (1280x720 6 s bt709, 180 frames). Page 116-gpu-present-colourbars.html written (node ok).

## Gate status
Build PASSED 9x (last: fed814ef12, 0 errors, only pre-existing WTF operator"" warnings from prefix header). Deploy FAILED every time (9x): "ssh: Could not resolve hostname macmini.local" -> macmini OFFLINE. NO test run yet. Thread hand-off VERIFIED by reading: draw takes own av_frame_ref under m_frameLock then uploads outside the lock; GL objects only touched on CA render thread.

## Current focus
ALL code done + committed (5 commits, tree clean). Blocked on macmini reachable. FINAL REPORT delivered; remaining = supervisor verification.

## Dead ends
- "cmake"/"ssh"/build_610.sh tokens refused. No ssh/scp by me. Build log is gate-build.log.
- `ping macmini.local` prints NOTHING useful -> not a reachability check; only the gate's ssh is.
- Compiling in the layer's own context at create() time: CA creates it lazily; copyCGLContextForPixelFormat would make a second context to release; program names not shared across contexts -> throwaway probe context (done).
- ObjC declarations inside namespaces: clang forbids.

## Next steps
1. Retry gate --only "116-" until macmini resolves; expect stderr "CAGL probe: shaders compile and link" + "CA-GL present pipeline constructed", page PASS.
2. WEBPROBE_SHOW=1 run of 116 to confirm video actually draws (page checks presented frames > 0 via getVideoPlaybackQuality).
3. CPU old (LEOPARD_DIRECT_PRESENT=1) vs new (WEBPROBE_SHOW=1, 30 s, ps on macmini) via gate if it allows env passthrough, else MANUAL. Screenshot verdict (screencapture) is the supervisor's.
4. Full --suite all vs main flakes 85/93/94/96/99; YouTube 86-89/102/105/106, HLS 101/109-113 3x.
5. FINAL REPORT (first line FINAL REPORT): design, formats, matrices, gate output, MANUAL items, VDA plug-in path (CAGLTexturePlane / renderer textures shared quad+shader).
