p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s=open(p).read()
old="""    m_fullscreenHidden.store(false);
    m_fullscreenVisible.store(false);
    cancelFullscreenIdleReveal();
"""
new="""    m_fullscreenHidden.store(false);
    m_fullscreenVisible.store(false);
    m_fullscreenPendingPresent.store(false); // a frame still in flight is drawn or discarded by the loop; the queue must flow to the layer now
    m_fullscreenShowPending.store(false);
    cancelFullscreenIdleReveal();
"""
assert s.count(old)==1
open(p,'w').write(s.replace(old,new)); print("ok")
