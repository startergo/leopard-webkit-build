p = '.agent/splice4.py'
s = open(p).read()
a = s.index("# (f) destructor")
head, tail = s[:a], s[a:]
# tail = "# (f) ...\nrep('''OLD''',\n'''NEW''')\n\nopen(MM..."
i1 = tail.index("rep('''")
i2 = tail.index("''',\n'''", i1)
i3 = tail.index("''')\n", i2 + 5)
old = tail[i1 + len("rep('''"):i2]
new = tail[i2 + len("''',\n'''"):i3]
assert old.startswith("FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()\n{\n    // The render thread"), old[:90]
assert new.startswith("FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()\n{\n    // The render thread\n    stopFullscreenRenderThread();\n    if (s_fullscreenPipeline == this)"), new[:160]
tail2 = tail[:i1] + "rep('''" + new + "''',\n'''" + old + "''')" + tail[i3 + len("''')"):]
open(p, 'w').write(head + tail2)
print('fix10 ok')
