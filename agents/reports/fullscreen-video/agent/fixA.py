p='.agent/sliceA.txt'
s=open(p).read()
def rep(old,new):
    global s
    assert s.count(old)==1, old
    s=s.replace(old,new)
rep('if (!strcmp(env, "0")) && !strcmp(env, "0")) {', 'if (!strcmp(env, "0")) {')
rep('NSOpenGLPixelFormat* [[NSOpenGLPixelFormat alloc] initWithAttributes:attributes];', 'NSOpenGLPixelFormat* format = [[NSOpenGLPixelFormat alloc] initWithAttributes:attributes];')
rep('''    cancelFullscreenIdleReveal();
    FFmpegFullscreenIdleToken* token = [[[FFmpegFullscreenIdleToken alloc] init] autorelease];
    m_fullscreenIdleToken = (__bridge_retained void*)token;
''', '''    FFmpegCAGLPresentPipeline* pipeline = this;
    cancelFullscreenIdleReveal();
    FFmpegFullscreenIdleToken* token = [[FFmpegFullscreenIdleToken alloc] init]; // owned by m_fullscreenIdleToken
    m_fullscreenIdleToken = (__bridge_retained void*)token;
''')
open(p,'w').write(s)
