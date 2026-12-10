import sys
p = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s = open(p).read()
def rep(old, new, count=1):
    global s
    assert s.count(old) == count, (s.count(old), old[:90])
    s = s.replace(old, new)

rep("""- (void)drawInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds;
- (BOOL)drawPlanes:""", """- (void)drawInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds;
- (BOOL)renderCurrentFrameInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds;
- (BOOL)drawPlanes:""")
open(p, 'w').write(s)
print("ok")
