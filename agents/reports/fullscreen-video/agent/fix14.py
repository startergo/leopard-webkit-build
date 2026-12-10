#!/usr/bin/python
import io, sys
p = "Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm"
s = io.open(p, "r", encoding="utf-8").read()
orig = s

def rep(old, new, n=1):
    global s
    c = s.count(old)
    assert c == n, "count(%r) = %d, expected %d" % (old[:60], c, n)
    s = s.replace(old, new)

# --- FIX A: static s_fullscreenActivePipeline defined after its uses in the dtor -> move it up ---
old_def = ("// The pipeline currently showing through the direct surface (set on the main thread in fullscreenFindAndEnter,\n"
           "// cleared in exitFullscreenDisplay and the destructor). Used by enqueueFrameForDraw() to route frames.\n"
           "static FFmpegCAGLPresentPipeline* s_fullscreenActivePipeline = nullptr;\n\n")
rep(old_def, "")

anchor = "static FFmpegCAGLPresentPipeline* s_fullscreenPipeline = nullptr;\n"
assert s.count(anchor) == 1
new_block = anchor + ("\n"
    "// The pipeline currently showing through the direct surface (set on the main thread in fullscreenFindAndEnter,\n"
    "// cleared in exitFullscreenDisplay and the destructor). Used by enqueueFrameForDraw() to route frames.\n"
    "static FFmpegCAGLPresentPipeline* s_fullscreenActivePipeline = nullptr;\n")
rep(anchor, new_block)

# --- FIX B: the bridge was never created -> lazily create it in fullscreenFindAndEnter() ---
old_enter = ("    if (m_fullscreenActive.load())\n"
             "        return;\n"
             "    const char* reas")
new_enter = ("    if (m_fullscreenActive.load())\n"
             "        return;\n"
             "    if (!m_fullscreenBridge) {\n"
             "        FFmpegFullscreenBridge* newBridge = [[FFmpegFullscreenBridge alloc] init];\n"
             "        if (!newBridge) {\n"
             "            noteFullscreenPath(false, \"could not allocate the fullscreen bridge\");\n"
             "            return;\n"
             "        }\n"
             "        m_fullscreenBridge = (__bridge_retained void*)newBridge; // +1 for the pipeline, the alloc's +1 is dropped below\n"
             "        [newBridge release];\n"
             "    }\n"
             "    const char* reas")
rep(old_enter, new_enter)

io.open(p, "w", encoding="utf-8").write(s)
print("OK: %d -> %d bytes" % (len(orig), len(s)))
