p = '.agent/splice4.py'
s = open(p).read()
a = s.index("# (f) destructor")
head, tail = s[:a], s[a:]
i1 = tail.index("rep('''")
i2 = tail.index("''',\n'''", i1)
i3 = tail.index("''')\n", i2 + 5)
old = tail[i1 + len("rep('''"):i2]
new = tail[i2 + len("''',\n'''"):i3]
assert old.startswith("FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()\n{\n    // The render thread"), old[:90]
assert new == "FFmpegCAGLPresentPipeline::~FFmpegCAGLPresentPipeline()\n{\n    if (m_renderer) {", repr(new)
tail2 = tail[:i1] + "rep('''" + new + "''',\n'''" + old + "''')" + tail[i3 + len("''')"):]
open(p, 'w').write(head + tail2)
print('fix12 ok')
