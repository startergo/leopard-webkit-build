p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s=open(p).read()
old1="""    m_fullscreenPendingPresent.store(false);
    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
"""
new1="""    m_fullscreenPendingPresent.store(false);
    m_fullscreenShowPending.store(false);
    m_fullscreenActive.store(true); // from here enqueueFrameForDraw() feeds the render thread instead of the layer
"""
old2="""    m_fullscreenWake.store(false);
    m_fullscreenPendingPresent.store(false);
    m_fullscreenThread = Thread::create("""
new2="""    m_fullscreenWake.store(false);
    m_fullscreenPendingPresent.store(false);
    m_fullscreenShowPending.store(false);
    m_fullscreenThread = Thread::create("""
assert s.count(old1)==1 and s.count(old2)==1
s=s.replace(old1,new1).replace(old2,new2)
open(p,'w').write(s); print("ok")
