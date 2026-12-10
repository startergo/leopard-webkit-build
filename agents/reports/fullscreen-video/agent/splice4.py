#!/usr/bin/python
# Splice the direct fullscreen surface into FFmpegCAGLPresentPipeline.mm.
import re, sys
MM = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
src = open(MM).read()

def rep(old, new, count=1):
    global src
    n = src.count(old)
    assert n == count, 'count=%d for %r' % (n, old[:80])
    src = src.replace(old, new)

# (a) statics + idle token interface before sliceA (sliceA starts with ffmpegFullscreenParentWindow)
sliceA = open('.agent/sliceA.txt').read()
sliceB = open('.agent/sliceB.txt').read()

prelude = r'''
// MARK: - Direct fullscreen surface (bypasses Core Animation)
//
// In element fullscreen the video layer is one layer among many that Core Animation and the WindowServer
// composite at the full display resolution on every refresh, on the main thread's schedule: measured ~32
// redraws/s on YouTube (720p60) although the decoder delivers 60. A borderless NSWindow on top of the fullscreen
// window with its own vsynced NSOpenGLContext, drawn by a dedicated render thread, takes the video out of that
// tree: the frame goes decoder -> renderer -> GL, once per refresh, no CA transaction, no main thread.
//
// The surface uses its own FFmpegCAGLRenderer instance (GL objects belong to one context) but the same drawing
// code (renderCurrentFrameInCGLContext:bounds:), so colour conversion, letterboxing and range handling are shared.
//
// Transitions are driven by the existing "LeopardVideoLayerTreeChanging" observer below (WebFullScreenController
// posts 5 s at the start of the enter/exit animation and 1.5 s when it finishes): enter when the enter animation
// has finished, leave at the start of the exit animation so the layer shows the video again before the window shrinks.

@interface FFmpegFullscreenIdleToken : NSObject {
@public
    BOOL cancelled;
}
@end
@implementation FFmpegFullscreenIdleToken
@end

// The pipeline whose video is (about to be) in element fullscreen; set on the main thread by create(), cleared by
// the destructor. Read by the notification observer, which WebFullScreenController notifies on the main thread.
static FFmpegCAGLPresentPipeline* s_fullscreenPipeline = nullptr;
'''

# (b) the slices go right before the closing namespace brace
endmark = '\n} // namespace WebCore\n'
i = src.rfind(endmark)
assert i > 0
src = src[:i] + '\n' + prelude + '\n' + sliceA.rstrip('\n') + '\n\n' + sliceB.rstrip('\n') + '\n' + src[i:]

# (c) observer block: forward to the fullscreen pipeline
rep('''                double seconds = [[[note userInfo] objectForKey:@"seconds"] doubleValue];
                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
            }];''',
'''                double seconds = [[[note userInfo] objectForKey:@"seconds"] doubleValue];
                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
                FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(s_fullscreenPipeline, seconds);
            }];''')

# (d) create(): remember the pipeline for the observer
rep('''        pipeline->m_renderer = (__bridge void*)renderer;
        WTFLogAlways("[FFmpeg MSE] CA-GL present pipeline constructed''',
'''        pipeline->m_renderer = (__bridge void*)renderer;
        pipeline->noteFullscreenPipeline(pipeline.get());
        WTFLogAlways("[FFmpeg MSE] CA-GL present pipeline constructed''')

# (e) enqueueFrameForDraw: in fullscreen the render thread draws, no CA commit
rep('''    [renderer setCurrentFrame:frame
                      colour:colour
               sarNumerator:frame->sample_aspect_ratio.num
               sarDenominator:frame->sample_aspect_ratio.den];
    // This runs on the display-link thread''',
'''    [renderer setCurrentFrame:frame
                      colour:colour
               sarNumerator:frame->sample_aspect_ratio.num
               sarDenominator:frame->sample_aspect_ratio.den];
    // Direct fullscreen surface active: its render thread presents the frame at the next refresh; no CA transaction
    // (the layer keeps the last frame it drew, so nothing flashes when the surface goes away again).
    if (m_fullscreenActive.load()) {
        if (!m_fullscreenPendingPresent.exchange(true))
            fullscreenWakeRenderThread();
        return true;
    }
    // This runs on the display-link thread''')

# (f) destructor: stop the render thread first, then forget the pipeline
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

open(MM, 'w').write(src)
print('ok')
