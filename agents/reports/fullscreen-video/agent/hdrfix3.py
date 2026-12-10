p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
s=open(p).read()
def rep(old,new):
    global s
    assert s.count(old)==1, old
    s=s.replace(old,new)
rep("    void fullscreenMouseMoved(unsigned generation);     // main thread (local NSEvent monitor): hide the surface\n",
    "    void fullscreenMouseMoved();                // main thread (local NSEvent monitor): hide the surface\n")
open(p,'w').write(s)
p='.agent/sliceA.txt'
s=open(p).read()
rep("        GLint swapInterval = 1;\n        [context setValues:[NSOpenGLContext currentContext] ? &swapInterval : &swapInterval forParameter:NSOpenGLCPSwapInterval];\n",
    "        GLint swapInterval = 1; // vsync: flushBuffer waits for the display refresh\n        [context setValues:&swapInterval forParameter:NSOpenGLCPSwapInterval];\n")
open(p,'w').write(s)
