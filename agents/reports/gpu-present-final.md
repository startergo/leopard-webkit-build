FINAL REPORT

## Design: `FFmpegCAGLPresentPipeline` — GPU present via `CAOpenGLLayer`, no readback

**Files (all in `Source/WebCore/platform/graphics/ffmpeg/`, committed on `ffmpeg/gpu-present`, tree clean, 5 commits, HEAD `fed814ef12`):**
- `FFmpegCAGLPresentPipeline.{h,mm}` — new (the pipeline, GLSL shaders, ObjC renderer + layer at file scope, `probeCAGLSupport()`).
- `MediaPlayerPrivateFFmpeg.cpp` — only the pipeline-selection block (`createVideoPresentPipeline()`).
- `PlatformMac.cmake`, `SourcesCocoa.txt` — new source listed.
- `tests/offline/webcore/js/116-gpu-present-colourbars.html` + `media/gpu/bars.mp4` (640×360, 30 fps, 12 s, 360 frames) and `bars709.mp4` (1280×720 bt709, 180 frames) — outside the worktree, not committed.

**Pipeline selection** (`createVideoPresentPipeline`, in order, each outcome logged): `LEOPARD_DIRECT_PRESENT=1` → Direct; `WebKitVideoGPUPresent=NO` default → Direct; `LEOPARD_GL_PRESENT=1` + `USE(GSTREAMER_GL)` → legacy GL (readback) pipeline; else `FFmpegCAGLPresentPipeline::create()`, which first runs `probeCAGLSupport()` and returns `nullptr` on any failure → automatic fallback to `FFmpegDirectPresentPipeline`. The probe picks a pixel format (`kCGLPFADoubleBuffer|Accelerated|Color24|Alpha8|Depth0`), creates a throwaway context, requires `GL_ARB_texture_rectangle` in `glGetString(GL_EXTENSIONS)`, compiles+links the real shaders, and destroys it — so no shader/driver failure ever reaches a frame.

**Driving model — synchronous `CAOpenGLLayer` (`asynchronous = NO`), driven by the existing CVDisplayLink → `pullAndPresentToLayer`.** Chosen over the asynchronous "new frame ready" model because: (a) it keeps frame selection, pacing, `currentTime`, queue caps and A/V sync *entirely* in the existing pipeline/MediaPlayer contract (the task's requirement), so sync cannot get worse; (b) the 10.6 `CAOpenGLLayer.h` documents that for a non-asynchronous layer the contents are updated only on `-setNeedsDisplay`, which is exactly "display link picked frame → `setNeedsDisplay` → CA draws on its render thread"; (c) asynchronous layers require `canDrawInCGLContext` to answer for *every* refresh, which would make CA pull frames at display rate rather than at decoded-frame rate. `pushFrame` does only `av_frame_ref` + queue — **zero CPU conversion**.

**Draw path (`drawInCGLContext`)**: `CGLSetCurrentContext`; viewport + `glOrtho(0,w,0,h,-1,1)` with letterbox and SAR folded into the ortho; blend/depth/cull/lighting/scissor off; clear black; program + uniforms; one `GL_TRIANGLE_STRIP` quad (TL,TR,BL,BR); then `[super drawInCGLContext:]` which flushes. **No `glReadPixels`.**

**Formats handled** (RECT textures, `GL_UNPACK_ROW_LENGTH = stride/pixelBytes`, `glTexImage2D` on size/format change else `glTexSubImage2D`, textures reused per plane):
- I420 / YV12: three `GL_LUMINANCE` planes (YV12 = swapped U/V order).
- NV12: Y `GL_LUMINANCE`, UV `GL_LUMINANCE_ALPHA` (`.ra` layout); NV21: `.ar` layout.
- 10-bit (e.g. H.264 High10, VP9 Profile 2, AV1 10-bit): `GL_LUMINANCE16` with a normaliser folded into `u_yuvOffset`/`u_yuvToRgb` so the shader body is unchanged.
- Colour: `u_yuvToRgb` built column-major from the frame's `colorspace` (BT.601 default; BT.709/`AVCOL_SPC_BT709`/`SMPTE170M`-vs-`BT709` mapping) and `color_range` (limited: Y offset 16/255 with 1.164 luma scaling; full: offset 0, scale 1.0). I verified numerically that the stored matrix reproduces the 601-limited coefficients (1.164/0/1.596, −0.391/−0.813, 2.017).
- Orientation verified by reading: GL pixel-space origin is bottom-left, the quad's top edge samples v = 0 = decoder row 0 = image top → upright, no flip.

**Thread hand-off (verified by reading):** display-link thread → `enqueueFrameForDraw` takes `m_pendingLock`, `setCurrentFrame` does its own `av_frame_ref` under the renderer's `WTF::Lock`; `drawInCGLContext` takes its *own* `av_frame_ref` under that lock, releases the lock, and uploads from its private reference — so `setCurrentFrame`/`invalidate` may free the previous frame concurrently (refcounted planes stay alive). GL objects are touched only on CA's render thread.

## VDA plug-in path
A hardware-decode task that hands over 2vuy IOSurfaces via `CGLTexImageIOSurface2D + GL_YCBCR_422_APPLE` plugs in as a new *frame source* for the renderer: the quad geometry, letterbox/SAR ortho, program and uniform plumbing are independent of `CAGLTexturePlane`/`uploadPlane`, so the source only needs to bind its texture to unit 0 and set `u_yuvToRgb`/`u_yuvOffset` to pass-through (Apple's `GL_YCBCR_422_APPLE` does the YUV→RGB conversion in the sampler). `pushFrame` can be extended with a sibling `pushGPUFrame(...)` that carries the surface instead of an `AVFrame*` — the `FFmpegPresentPipeline` contract is unchanged.

## Gate output
```
=== building gpu-present -> build-610-gpu-present
...
ssh: Could not resolve hostname macmini.local: nodename nor servname provided, or not known
cannot reach macmini
```
Build succeeded every time (0 errors; only the pre-existing `operator""` prefix-header warnings). **Deploy failed on all 9 attempts** — the macmini was offline/unresolvable for the whole session, so **no test run, CPU measurement or screenshot was possible**.

## NOT verified (supervisor must do on the macmini)
1. `WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/gpu-present --suite js --only "116-"` → expect PASS; with `WEBPROBE_STDERR=1` stderr should contain `[FFmpeg MSE] CAGL probe: shaders compile and link` and `CA-GL present pipeline constructed`.
2. **Visual check**: `WEBPROBE_SHOW=1` short run of 116, `screencapture` on the macmini, compare colours/orientation to `LEOPARD_DIRECT_PRESENT=1` run of the same page.
3. **CPU%** (30 s each, `ps`, same page, 720p and 1080p H.264 + VP9 MSE pages 86–89): `LEOPARD_DIRECT_PRESENT=1` vs default.
4. Full `--suite all` vs main (flakes 85/93/94/96/99, 114 flaky on main); YouTube 86-89/102/105/106 and HLS 101/109-113 3×.
5. Gate media `tests/offline/webcore/js/media/gpu/{bars,bars709}.mp4` must exist on the macmini (they're generated outside the worktree; regenerate with `ffmpeg` from the 116 heredoc if the rsync skipped them).

## MANUAL items (outside writable area)
- None required for the code. Only the gate media/page (116, outside the worktree, written in place, not committed) needs the supervisor to confirm it was rsynced to the macmini.
- `defaults write <app> WebKitVideoGPUPresent -bool NO` is the user-facing escape hatch (I was not permitted to run `defaults write`; code path is read via `CFPreferences` at pipeline creation).

FINAL REPORT ends.
