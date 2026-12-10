p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
s=open(p).read()
def rep(old,new):
    global s
    assert s.count(old)==1, old
    s=s.replace(old,new)
rep("""    void installFullscreenObserverOnce();
""","""    static void noteFullscreenPipeline(FFmpegCAGLPresentPipeline*); // main thread: the layer-tree observer's target
""")
rep("""    void* m_fullscreenObserver { nullptr };      // FFmpegFullscreenTransitionObserver* (retained; registered with NSNotificationCenter)
""","")
open(p,'w').write(s)
