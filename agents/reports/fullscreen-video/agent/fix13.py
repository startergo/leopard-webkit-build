#!/usr/bin/python
# fix13.py: restructure the fullscreen bridge / statics so the destructor compiles, fix render-loop bridge ownership.
import re, sys
P = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s = open(P).read()

def rep(old, new, count=1):
    global s
    n = s.count(old)
    assert n == count, (n, old[:80])
    s = s.replace(old, new)

# 1. Remove the obsolete IdleToken class and its comment header block for s_fullscreenPipeline
old_cls = '''@interface FFmpegFullscreenIdleToken : NSObject {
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
rep(old_cls, '''// The pipeline currently showing through the direct surface (set on the main thread in fullscreenFindAndEnter,
// cleared in exitFullscreenDisplay and the destructor). Used by enqueueFrameForDraw() to route frames.
static FFmpegCAGLPresentPipeline* s_fullscreenActivePipeline = nullptr;
''')

# 2. Insert the Bridge class + s_fullscreenPipeline + forward declarations right before the destructor (after the FullscreenSurface category @end).
anchor = '''namespace WebCore {

#pragma mark - FFmpegCAGLPresentPipeline
'''
rep(anchor, '''// What asynchronous blocks capture instead of the C++ pipeline (a block retains ObjC objects, not C++ pointers).
// The destructor nulls `pipeline` before anything is torn down, so a block that runs late does nothing.
@interface FFmpegFullscreenBridge : NSObject {
@public
    WebCore::FFmpegCAGLPresentPipeline* pipeline; // not owned; null once the pipeline is destroyed
    unsigned idleGeneration;                      // bumped on every mouse event / cancel: stale reveal blocks do nothing
}
@end

@implementation FFmpegFullscreenBridge
- (id)init
{
    if (!(self = [super init]))
        return nil;
    pipeline = nullptr;
    idleGeneration = 0;
    return self;
}
@end

namespace WebCore {

// The pipeline whose video is (about to be) in element fullscreen; set on the main thread by create(), cleared by
// the destructor. Read by the notification observer, which WebFullScreenController notifies on the main thread.
static FFmpegCAGLPresentPipeline* s_fullscreenPipeline = nullptr;

// Forward declarations of the things the destructor needs (defined in the fullscreen section below).
static void releaseFullscreenSurfaceObjects(NSWindow*, NSOpenGLContext*, FFmpegCAGLRenderer*);
static NSWindow* ffmpegFullscreenParentWindow();

#pragma mark - FFmpegCAGLPresentPipeline
''')

# 3. Render loop: keep the +1 retain for the whole loop, release at the end (no autorelease of a +1 object).
rep('''    FFmpegFullscreenBridge* bridge = (__bridge_retained FFmpegFullscreenBridge*)m_fullscreenBridge;
    [bridge autorelease]; // lives for the whole loop; the block below retains it too
''', '''    FFmpegFullscreenBridge* bridge = (__bridge_retained FFmpegFullscreenBridge*)m_fullscreenBridge; // +1, released at loop end
''')
rep('''    [NSOpenGLContext clearCurrentContext];
}

void FFmpegCAGLPresentPipeline::stopFullscreenRenderThread()''', '''    [NSOpenGLContext clearCurrentContext];
    [bridge release];
}

void FFmpegCAGLPresentPipeline::stopFullscreenRenderThread()''')

# 4. Teardown must also drop the bridge if it exists (dtor path is handled in dtor). Nothing else.

open(P, 'w').write(s)
print("ok")
