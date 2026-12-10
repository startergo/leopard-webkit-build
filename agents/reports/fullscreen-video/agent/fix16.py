import re,io
p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s=open(p).read()
def rep(old,new,cnt=1):
    global s
    assert s.count(old)==cnt, (old[:60], s.count(old))
    s=s.replace(old,new)
# 1. hold rule: do not dequeue a frame while the fullscreen surface has not drawn the previous one
rep("""        double frontPts = m_decodedQueue.first().pts;
        if (frontPts > currentTimeSeconds)
            return false; // future frame — hold current display
""","""        double frontPts = m_decodedQueue.first().pts;
        if (frontPts > currentTimeSeconds)
            return false; // future frame — hold current display
        if (m_fullscreenActive.load(std::memory_order_acquire) && m_fullscreenPendingPresent.load(std::memory_order_acquire))
            return false; // fullscreen surface still drawing the previous frame — hold (the frame stays queued, nothing lost)
""")
# 2. render loop: flag stays set until the draw is done; separate flag for the main-queue 'show' coalescing
rep("""        m_fullscreenPendingPresent.store(false); // consumed: enqueueFrameForDraw() may wake us for the next frame again
        [context makeCurrentContext];""","""        // m_fullscreenPendingPresent stays set until the frame is on screen: pullAndPresentToLayer() holds the queue meanwhile.
        [context makeCurrentContext];""")
rep("""        CGLUnlockContext(cgl);
        [NSOpenGLContext clearCurrentContext];
        if (!drew)
            continue;
        ++draws;
        double now = leopardNowSeconds();
        if (!firstDrawAt)
            firstDrawAt = now;
        if (!m_fullscreenPendingPresent.exchange(true))
            dispatch_async(dispatch_get_main_queue(), ^{ fullscreenDidDraw(bridge); });
""","""        CGLUnlockContext(cgl);
        [NSOpenGLContext clearCurrentContext];
        if (!drew) {
            // Nothing drawn (renderer had no frame): let the queue flow again so the display link can hand us the next one.
            m_fullscreenPendingPresent.store(false, std::memory_order_release);
            continue;
        }
        ++draws;
        double now = leopardNowSeconds();
        if (!firstDrawAt)
            firstDrawAt = now;
        m_fullscreenPendingPresent.store(false, std::memory_order_release); // frame is on screen (flushBuffer returned)
        if (!m_fullscreenShowPending.exchange(true))
            dispatch_async(dispatch_get_main_queue(), ^{ fullscreenDidDraw(bridge); }); // coalesced: orders the surface in once
""")
# 3. fullscreenDidDraw: clear the show-pending flag
rep("""    if (!m_fullscreenActive.load() || !m_fullscreenThread)
        return;
    if (m_fullscreenHidden.load())
        return;
    if (!m_fullscreenVisible.load()) {""","""    m_fullscreenShowPending.store(false, std::memory_order_release);
    if (!m_fullscreenActive.load() || !m_fullscreenThread)
        return;
    if (m_fullscreenHidden.load())
        return;
    if (!m_fullscreenVisible.load()) {""")
open(p,'w').write(s)
h='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
t=open(h).read()
old="    std::atomic<bool> m_fullscreenPendingPresent { false }; // render thread -> main: a frame was drawn, show the surface\n"
assert t.count(old)==1
t=t.replace(old,"    std::atomic<bool> m_fullscreenPendingPresent { false }; // a frame was handed to the fullscreen renderer and not drawn yet (queue holds meanwhile)\n    std::atomic<bool> m_fullscreenShowPending { false };    // 'order the surface in' dispatched to the main thread\n")
open(h,'w').write(t)
print("ok")
