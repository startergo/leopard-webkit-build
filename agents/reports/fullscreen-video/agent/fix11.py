p = '.agent/splice4.py'
s = open(p).read()
old = '''\'\'\'FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()
{
    // The render thread dereferences this and its renderer: stop it before anything else goes away.
    stopFullscreenRenderThread();
    if (s_fullscreenPipeline == this)
        s_fullscreenPipeline = nullptr;
    if (m_renderer) {\'\'\')'''
new = '''\'\'\'FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()
{
    if (m_renderer) {\'\'\')'''
assert s.count(old) == 1, s.count(old)
open(p, 'w').write(s.replace(old, new))
print('fix11 ok')
