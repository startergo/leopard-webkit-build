p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
s=open(p).read()
def rep(old,new):
    global s
    assert s.count(old)==1, old
    s=s.replace(old,new)
rep("""    void handleFullscreenTransition(double busySeconds);
""","""    void handleFullscreenTransition(double busySeconds);
    double m_fullscreenExitedAt { 0 };                // main thread: monotonic seconds of the last exit (ignores the exit-finish note)
""")
rep("""    void enterFullscreenDisplay(void* parentWindow); // NSWindow*
""","")
open(p,'w').write(s)
