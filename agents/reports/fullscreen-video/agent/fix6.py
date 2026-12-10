#!/usr/bin/env python3
# fix6.py: bridge allocation at enter + HAZARD B routing in handleFullscreenTransitionOf. Run after fix5.py.
def rw(p, pairs):
    s = open(p).read()
    for old, new in pairs:
        assert s.count(old) == 1, (p, old[:70], s.count(old))
        s = s.replace(old, new)
    open(p, 'w').write(s)

rw('.agent/sliceA.txt', [
    ('''    m_fullscreenPendingPresent.store(false);
    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
    s_fullscreenActivePipeline = this;
    startFullscreenRenderThread();''',
     '''    // The bridge is what the monitor / reveal / didDraw blocks capture; one per pipeline, made here and kept.
    if (!m_fullscreenBridge)
        m_fullscreenBridge = (__bridge_retained void*)[[FFmpegFullscreenBridge alloc] init];
    m_fullscreenPendingPresent.store(false);
    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
    s_fullscreenActivePipeline = this;
    startFullscreenRenderThread();'''),
])

rw('.agent/sliceB.txt', [
    ('''void FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(FFmpegCAGLPresentPipeline* pipeline, double busySeconds)
{
    if (!pipeline)
        return;
    pipeline->handleFullscreenTransition(busySeconds);
}''',
     '''void FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(FFmpegCAGLPresentPipeline* pipeline, double busySeconds)
{
    // Main thread (the notification observer). `pipeline` is the newest pipeline (the one whose video most likely goes
    // fullscreen); the one whose surface is on screen may be an older one, so it gets the note as well.
    if (pipeline)
        pipeline->handleFullscreenTransition(busySeconds);
    FFmpegCAGLPresentPipeline* active = s_fullscreenActivePipeline;
    if (active && active != pipeline)
        active->handleFullscreenTransition(busySeconds);
}'''),
])
print('fix6 ok')
