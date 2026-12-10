#!/usr/bin/env python3
# fix7.py: remaining splice4.py edits (fix5.py applied its prelude pair, then failed on a mis-copied text).
p = '.agent/splice4.py'
s = open(p).read()
def rep(old, new):
    global s
    assert s.count(old) == 1, (old[:70], s.count(old))
    s = s.replace(old, new)

rep('''        if (!m_fullscreenPendingPresent->exchange(true))
            fullscreenWakeRenderThread();''',
    '''        if (!m_fullscreenPendingPresent.exchange(true))
            fullscreenWakeRenderThread();''')

rep('''FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()
{
    if (m_renderer) {''',
    '''FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()
{
    // The render thread dereferences this and its renderer: stop it before anything else goes away.
    stopFullscreenRenderThread();
    FFmpegFullscreenBridge* bridge = (__bridge_transfer FFmpegFullscreenBridge*)m_fullscreenBridge;
    m_fullscreenBridge = nullptr;
    if (bridge)
        bridge->pipeline = nullptr; // blocks already queued on the main thread will do nothing
    [bridge release];
    if (s_fullscreenPipeline == this)
        s_fullscreenPipeline = nullptr;
    if (s_fullscreenActivePipeline == this)
        s_fullscreenActivePipeline = nullptr;
    if (m_fullscreenWindow || m_fullscreenGLContext || m_fullscreenRenderer) {
        // Never touch `this` from a block that may run after this destructor returns: capture the objects only.
        NSWindow* window = (__bridge_transfer NSWindow*)m_fullscreenWindow;
        m_fullscreenWindow = nullptr;
        NSOpenGLContext* context = (__bridge_transfer NSOpenGLContext*)m_fullscreenGLContext;
        m_fullscreenGLContext = nullptr;
        FFmpegCAGLRenderer* renderer = (__bridge_transfer FFmpegCAGLRenderer*)m_fullscreenRenderer;
        m_fullscreenRenderer = nullptr;
        id monitor = (__bridge_transfer id)m_fullscreenMouseMonitor;
        m_fullscreenMouseMonitor = nullptr;
        if (isMainThread()) {
            if (monitor)
                [NSEvent removeMonitor:monitor];
            releaseFullscreenSurfaceObjects(window, context, renderer);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (monitor)
                    [NSEvent removeMonitor:monitor];
                releaseFullscreenSurfaceObjects(window, context, renderer);
            });
        }
    } else if (m_fullscreenMouseMonitor) {
        id monitor = (__bridge_transfer id)m_fullscreenMouseMonitor;
        m_fullscreenMouseMonitor = nullptr;
        if (isMainThread())
            [NSEvent removeMonitor:monitor];
        else
            dispatch_async(dispatch_get_main_queue(), ^{ [NSEvent removeMonitor:monitor]; });
    }
    if (m_renderer) {''')

# fix5's dtor text was not applied (the script aborted before writing splice4.py) - nothing to undo.
open(p, 'w').write(s)
print('fix7 ok')
