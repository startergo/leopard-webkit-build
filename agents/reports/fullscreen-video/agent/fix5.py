#!/usr/bin/env python3
# fix5.py: IdleToken -> per-pipeline FFmpegFullscreenBridge (all async blocks capture the bridge, never `this`);
# render loop consumes the pending flag; active-pipeline static (HAZARD B); dtor-safe teardown (HAZARD C).
import re

def rw(p, pairs):
    s = open(p).read()
    for old, new in pairs:
        assert s.count(old) == 1, (p, old[:70], s.count(old))
        s = s.replace(old, new)
    open(p, 'w').write(s)

# ---------------- sliceA ----------------
A = '.agent/sliceA.txt'
s = open(A).read()

# 1) bridge comment near the top (replace the note about the observer target)
old = '''// fullscreen transitions: 5 at the START of enterFullScreen:/exitFullScreen:, 1.5 when the enter/exit animation FINISHED
// (the fullscreen window is key and on screen). The observer is the existing block installed by
// installLayerTreeObserverOnce(): it also feeds handleFullscreenTransition() for the pipeline registered with
// noteFullscreenPipeline(). The direct surface switches in once the enter animation is done and out at the start of the
// exit (before WebKit tears the window down), see handleFullscreenTransition().'''
new = '''// fullscreen transitions: 5 at the START of enterFullScreen:/exitFullScreen:, 1.5 when the enter/exit animation FINISHED
// (the fullscreen window is key and on screen). The observer is the existing block installed by
// installLayerTreeObserverOnce(): it also feeds handleFullscreenTransition() for the pipeline registered with
// noteFullscreenPipeline(). The direct surface switches in once the enter animation is done and out at the start of the
// exit (before WebKit tears the window down), see handleFullscreenTransition().
//
// Blocks that reach the main thread asynchronously (the NSEvent monitor, the delayed re-show after mouse activity, the
// "frame drawn" note from the render thread) capture the pipeline's FFmpegFullscreenBridge object, never `this` (a C++
// pointer is not retained by a block). The destructor nulls bridge->pipeline before tearing anything down.'''
assert s.count(old) == 1
s = s.replace(old, new)

# 2) noteFullscreenPipeline comment no longer needs changes; HAZARD B: enter/exit keep the active static
old = '''    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
    startFullscreenRenderThread();'''
new = '''    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
    s_fullscreenActivePipeline = this;
    startFullscreenRenderThread();'''
assert s.count(old) == 1
s = s.replace(old, new)

old = '''    if (!m_fullscreenActive.exchange(false))
        return;
    m_fullscreenHidden.store(false);'''
new = '''    if (!m_fullscreenActive.exchange(false))
        return;
    if (s_fullscreenActivePipeline == this)
        s_fullscreenActivePipeline = nullptr;
    m_fullscreenHidden.store(false);'''
assert s.count(old) == 1
s = s.replace(old, new)

# 3) mouse monitor / hide / reveal with the bridge
i = s.find('void FFmpegCAGLPresentPipeline::installFullscreenMouseMonitor()')
j = s.find('void FFmpegCAGLPresentPipeline::teardownFullscreenSurface()')
assert 0 < i < j
mouse = '''void FFmpegCAGLPresentPipeline::installFullscreenMouseMonitor()
{
    ASSERT(isMainThread());
    if (m_fullscreenMouseMonitor || !m_fullscreenBridge)
        return;
    FFmpegFullscreenBridge* bridge = (__bridge FFmpegFullscreenBridge*)m_fullscreenBridge;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSMouseMovedMask | NSLeftMouseDraggedMask | NSRightMouseDraggedMask | NSOtherMouseDraggedMask
                                                        handler:^NSEvent* (NSEvent* event) {
        if (bridge->pipeline)
            bridge->pipeline->fullscreenMouseMoved();
        return event; // never swallowed: the page's controls, WebKit and the fullscreen window see it too
    }];
    m_fullscreenMouseMonitor = (__bridge_retained void*)monitor;
}

void FFmpegCAGLPresentPipeline::removeFullscreenMouseMonitor()
{
    ASSERT(isMainThread());
    if (!m_fullscreenMouseMonitor)
        return;
    id monitor = (__bridge_transfer id)m_fullscreenMouseMonitor;
    m_fullscreenMouseMonitor = nullptr;
    [NSEvent removeMonitor:monitor];
}

void FFmpegCAGLPresentPipeline::fullscreenMouseMoved()
{
    ASSERT(isMainThread());
    if (!m_fullscreenActive.load())
        return;
    // Mouse activity means the user is after the page's controls: the surface gets out of the way until 2.5 s after
    // the last mouse event. Every event starts a new idle generation; a reveal block only fires if its generation is
    // still the current one.
    FFmpegFullscreenBridge* bridge = (__bridge FFmpegFullscreenBridge*)m_fullscreenBridge;
    if (!bridge)
        return;
    bridge->idleGeneration++;
    m_fullscreenHidden.store(true);
    if (m_fullscreenVisible.exchange(false))
        [(NSWindow*)m_fullscreenWindow orderOut:nil];
    unsigned generation = bridge->idleGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!bridge->pipeline || bridge->idleGeneration != generation)
            return;
        bridge->pipeline->fullscreenMouseIdleTimerFired();
    });
}

void FFmpegCAGLPresentPipeline::cancelFullscreenIdleReveal()
{
    ASSERT(isMainThread());
    FFmpegFullscreenBridge* bridge = (__bridge FFmpegFullscreenBridge*)m_fullscreenBridge;
    if (bridge)
        bridge->idleGeneration++; // pending reveal blocks see a stale generation and do nothing
}

void FFmpegCAGLPresentPipeline::fullscreenMouseIdleTimerFired()
{
    ASSERT(isMainThread());
    if (!m_fullscreenActive.load() || !m_fullscreenHidden.load())
        return;
    m_fullscreenHidden.store(false);
    // Shown again by fullscreenDidDraw() once the render thread has drawn the current frame (no stale picture).
    fullscreenWakeRenderThread();
}

'''
s = s[:i] + mouse + s[j:]

# 4) dtor-safe teardown (HAZARD C): hand the objects to a block instead of touching members on main later
old = '''void FFmpegCAGLPresentPipeline::teardownFullscreenSurface()
{
    ASSERT(isMainThread());
    removeFullscreenMouseMonitor();
    cancelFullscreenIdleReveal();
    NSWindow* window = (__bridge_transfer NSWindow*)m_fullscreenWindow;
    m_fullscreenWindow = nullptr;
    NSOpenGLContext* context = (__bridge_transfer NSOpenGLContext*)m_fullscreenGLContext;
    m_fullscreenGLContext = nullptr;
    FFmpegCAGLRenderer* renderer = (__bridge_transfer FFmpegCAGLRenderer*)m_fullscreenRenderer;
    m_fullscreenRenderer = nullptr;
    if (window) {
        [window orderOut:nil];
        [[window parentWindow] removeChildWindow:window];
        if (context)
            [context clearDrawable];
    }
    [renderer release];
    [context release];
    [window release];
}'''
new = '''// Releases the surface's window, context and renderer on the main thread. Called with the objects already taken out of
// the pipeline (teardownFullscreenSurface() / the destructor), so the block never dereferences the pipeline.
static void releaseFullscreenSurfaceObjects(NSWindow* window, NSOpenGLContext* context, FFmpegCAGLRenderer* renderer)
{
    if (window) {
        [window orderOut:nil];
        [[window parentWindow] removeChildWindow:window];
        if (context)
            [context clearDrawable];
    }
    [renderer release];
    [context release];
    [window release];
}

void FFmpegCAGLPresentPipeline::teardownFullscreenSurface()
{
    // Main thread. The render thread must already be stopped (the renderer and context go away here).
    ASSERT(isMainThread());
    ASSERT(!m_fullscreenThread);
    removeFullscreenMouseMonitor();
    cancelFullscreenIdleReveal();
    NSWindow* window = (__bridge_transfer NSWindow*)m_fullscreenWindow;
    m_fullscreenWindow = nullptr;
    NSOpenGLContext* context = (__bridge_transfer NSOpenGLContext*)m_fullscreenGLContext;
    m_fullscreenGLContext = nullptr;
    FFmpegCAGLRenderer* renderer = (__bridge_transfer FFmpegCAGLRenderer*)m_fullscreenRenderer;
    m_fullscreenRenderer = nullptr;
    releaseFullscreenSurfaceObjects(window, context, renderer);
}'''
assert s.count(old) == 1
s = s.replace(old, new)
open(A, 'w').write(s)

# ---------------- sliceB ----------------
B = '.agent/sliceB.txt'
s = open(B).read()

# pending flag consumed before drawing (frozen-picture bug)
old = '''        if (!m_fullscreenActive.load() || m_fullscreenHidden.load())
            continue;
        [context makeCurrentContext];'''
new = '''        if (!m_fullscreenActive.load() || m_fullscreenHidden.load())
            continue;
        m_fullscreenPendingPresent.store(false); // consumed: enqueueFrameForDraw() may wake us for the next frame again
        [context makeCurrentContext];'''
assert s.count(old) == 1
s = s.replace(old, new)

# didDraw: bridge instead of `this`, plus the safety net (HAZARD B)
old = '''        if (!m_fullscreenPendingPresent.exchange(true))
            dispatch_async(dispatch_get_main_queue(), ^{ fullscreenDidDraw(); });'''
new = '''        if (!m_fullscreenPendingPresent.exchange(true))
            dispatch_async(dispatch_get_main_queue(), ^{ fullscreenDidDraw(bridge); });'''
assert s.count(old) == 1
s = s.replace(old, new)

old = '''    unsigned draws = 0;
    double firstDrawAt = 0;
    double lastLogAt = leopardNowSeconds();'''
new = '''    FFmpegFullscreenBridge* bridge = (__bridge_retained FFmpegFullscreenBridge*)m_fullscreenBridge;
    [bridge autorelease]; // lives for the whole loop; the block below retains it too
    unsigned draws = 0;
    double firstDrawAt = 0;
    double lastLogAt = leopardNowSeconds();'''
assert s.count(old) == 1
s = s.replace(old, new)

old = s[s.find('void FFmpegCAGLPresentPipeline::fullscreenDidDraw()'):]
new = '''// Main thread, from the render thread once a frame reached the surface. Static: the block captured the bridge, not
// the pipeline, so this may run after the pipeline is gone (then bridge->pipeline is null).
static void fullscreenDidDraw(FFmpegFullscreenBridge* bridge)
{
    FFmpegCAGLPresentPipeline* pipeline = bridge->pipeline;
    if (!pipeline)
        return;
    pipeline->fullscreenDidDraw();
}

void FFmpegCAGLPresentPipeline::fullscreenDidDraw()
{
    // Main thread. The first frame is on screen: order the surface in (after the window
    // already shows the page's fullscreen black, so there is no white flash).
    if (!m_fullscreenActive.load() || !m_fullscreenThread)
        return;
    if (m_fullscreenHidden.load())
        return;
    if (!m_fullscreenVisible.load()) {
        m_fullscreenVisible.store(true);
        NSWindow* window = (__bridge NSWindow*)m_fullscreenWindow;
        if (window)
            [window orderFrontRegardless];
        WTFLogAlways("[FFmpeg MSE] fullscreen GL: surface ordered in");
    }
    // Safety net: if WebKit's fullscreen window is gone (or going) and we somehow missed the exit note, leave now
    // rather than leave a video surface on top of the desktop. Rate limited: the check walks [NSApp windows].
    double now = leopardNowSeconds();
    if (now - m_fullscreenLastWindowCheck < 0.5)
        return;
    m_fullscreenLastWindowCheck = now;
    if (!ffmpegFullscreenParentWindow())
        exitFullscreenDisplay();
}
'''
s = s.replace(old, new)
open(B, 'w').write(s)

# ---------------- header ----------------
H = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
rw(H, [
    ('''    void fullscreenDidDraw();                         // main thread, after a frame was drawn to the surface''',
     '''    void fullscreenDidDraw();                         // main thread, after a frame was drawn to the surface (static wrapper takes the bridge)'''),
    ('''    void* m_fullscreenIdleToken { nullptr };     // FFmpegFullscreenIdleToken* (owned, retained): cancels the pending re-show''',
     '''    void* m_fullscreenBridge { nullptr };         // FFmpegFullscreenBridge* (owned, retained): what async blocks capture instead of this'''),
    ('''    bool m_fullscreenPathLogged { false };
    bool m_fullscreenPathLoggedDirect { false };''',
     '''    double m_fullscreenLastWindowCheck { 0 }; // main thread: rate limit of the "fullscreen window still there?" check
    bool m_fullscreenPathLogged { false };
    bool m_fullscreenPathLoggedDirect { false };'''),
])

# ---------------- splice4.py ----------------
P = '.agent/splice4.py'
rw(P, [
    ('''@interface FFmpegFullscreenIdleToken : NSObject {
@public
    BOOL cancelled;
}
@end
@implementation FFmpegFullscreenIdleToken
@end

// The pipeline whose video is (about to be) in element fullscreen; set on the main thread by create(), cleared by
// the destructor. Read by the notification observer, which WebFullScreenController notifies on the main thread.
static FFmpegCAGLPresentPipeline* s_fullscreenPipeline = nullptr;
''',
     '''// What the asynchronous blocks of the direct fullscreen path capture (an Objective-C object is retained by a heap
// block even in MRR, a C++ `this` is not). `pipeline` is nulled by the pipeline's destructor, so a block that runs
// late sees null and does nothing. `idleGeneration` selects which delayed re-show after mouse activity is current.
@interface FFmpegFullscreenBridge : NSObject {
@public
    FFmpegCAGLPresentPipeline* pipeline;
    unsigned idleGeneration;
}
@end
@implementation FFmpegFullscreenBridge
- (id)init
{
    self = [super init];
    pipeline = nullptr;
    idleGeneration = 0;
    return self;
}
@end

// The pipeline whose video is (about to be) in element fullscreen; set on the main thread by create(), cleared by
// the destructor. Read by the notification observer, which WebFullScreenController notifies on the main thread.
static FFmpegCAGLPresentPipeline* s_fullscreenPipeline = nullptr;
// The pipeline whose direct surface is on screen right now (set on enter, cleared on exit and by the destructor): a
// second video created while the first is in fullscreen must not steal its exit note.
static FFmpegCAGLPresentPipeline* s_fullscreenActivePipeline = nullptr;
'''),
    ('''    if (m_fullscreenActive.load()) { if (!m_fullscreenPendingPresent->exchange(true)) fullscreenWakeRenderThread(); return true; }''',
     '''    if (m_fullscreenActive.load()) { if (!m_fullscreenPendingPresent.exchange(true)) fullscreenWakeRenderThread(); return true; }'''),
    ('''    // The render thread dereferences this and its renderer: stop it before anything else goes away.
    stopFullscreenRenderThread();
    if (s_fullscreenPipeline == this)
        s_fullscreenPipeline = nullptr;
''',
     '''    // The render thread dereferences this and its renderer: stop it before anything else goes away.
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
        // HAZARD C: never touch `this` from a block that may run after this destructor returns.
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
    }
    else if (m_fullscreenMouseMonitor) {
        id monitor = (__bridge_transfer id)m_fullscreenMouseMonitor;
        m_fullscreenMouseMonitor = nullptr;
        if (isMainThread())
            [NSEvent removeMonitor:monitor];
        else
            dispatch_async(dispatch_get_main_queue(), ^{ [NSEvent removeMonitor:monitor]; });
    }
'''),
])
print('fix5 ok')
