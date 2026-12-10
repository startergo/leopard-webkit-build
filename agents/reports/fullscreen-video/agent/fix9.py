p = '.agent/splice4.py'
s = open(p).read()
old = "                FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(s_fullscreenPipeline, seconds);\n            });''')"
new = "                FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(s_fullscreenPipeline, seconds);\n            }];''')"
assert s.count(old) == 1, s.count(old)
s = s.replace(old, new)
old2 = "                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);\n            });''',"
new2 = "                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);\n            }];''',"
assert s.count(old2) == 1, s.count(old2)
s = s.replace(old2, new2)
open(p, 'w').write(s)
print('fix9 ok')
