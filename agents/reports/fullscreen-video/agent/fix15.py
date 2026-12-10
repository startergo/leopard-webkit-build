#!/usr/bin/python
import io
p = "Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm"
s = io.open(p, "r", encoding="utf-8").read()
orig_len = len(s)

def rep(old, new, n=1):
    global s
    c = s.count(old)
    assert c == n, "count(%r) = %d, expected %d" % (old[:70], c, n)
    s = s.replace(old, new)

# (a) bridge->pipeline was never set: fullscreenDidDraw() would always return early, the surface never ordered in.
rep("        m_fullscreenBridge = (__bridge_retained void*)newBridge; // +1 for the pipeline, the alloc's +1 is dropped below\n"
    "        [newBridge release];\n"
    "    }\n",
    "        m_fullscreenBridge = (__bridge_retained void*)newBridge; // +1 for the pipeline, the alloc's +1 is dropped below\n"
    "        [newBridge release];\n"
    "    }\n"
    "    ((__bridge FFmpegFullscreenBridge*)m_fullscreenBridge)->pipeline = this; // read by the render thread's main-queue block\n")

# (b) createFullscreenSurface: alloc/init +1 AND __bridge_retained +1 => one window/context/renderer leaked per pipeline.
#     Store with __bridge_retained (pipeline's +1) and drop the alloc's +1, like the bridge above.
rep("        m_fullscreenWindow = (__bridge_retained void*)window;\n"
    "        m_fullscreenGLContext = (__bridge_retained void*)context; // +1 from initWithContentRect:pixelFormat:outContext:\n",
    "        m_fullscreenWindow = (__bridge_retained void*)window; // +1 for the pipeline ...\n"
    "        m_fullscreenGLContext = (__bridge_retained void*)context; // ... +1 for the pipeline (context is +1 from the init)\n"
    "        [window release]; // ... the alloc/init +1 is dropped here\n"
    "        [context release];\n")
rep("        m_fullscreenRenderer = (__bridge_retained void*)renderer;\n"
    "        [parent addChildWindow:window ordered:NSWindowAbove];\n",
    "        m_fullscreenRenderer = (__bridge_retained void*)renderer;\n"
    "        [renderer release];\n"
    "        [parent addChildWindow:(__bridge NSWindow*)m_fullscreenWindow ordered:NSWindowAbove];\n")

# (c) C-style casts of void* holding ObjC objects -> __bridge (ARC-correct, consistent with the rest of the file).
rep("    NSOpenGLContext* context = (NSOpenGLContext*)m_fullscreenGLContext;\n"
    "    NSWindow* window = (NSWindow*)m_fullscreenWindow;\n"
    "    [window setFrame:frame display:NO];\n",
    "    NSOpenGLContext* context = (__bridge NSOpenGLContext*)m_fullscreenGLContext;\n"
    "    NSWindow* window = (__bridge NSWindow*)m_fullscreenWindow;\n"
    "    [window setFrame:frame display:NO];\n")
rep("    [(NSWindow*)m_fullscreenWindow orderOut:nil];\n"
    "    // The layer path resumes with the next displayed frame",
    "    [(__bridge NSWindow*)m_fullscreenWindow orderOut:nil];\n"
    "    // The layer path resumes with the next displayed frame")
rep("    if (m_fullscreenVisible.exchange(false))\n"
    "        [(NSWindow*)m_fullscreenWindow orderOut:nil];\n",
    "    if (m_fullscreenVisible.exchange(false))\n"
    "        [(__bridge NSWindow*)m_fullscreenWindow orderOut:nil];\n")

io.open(p, "w", encoding="utf-8").write(s)
print("OK: %d -> %d bytes" % (orig_len, len(s)))
