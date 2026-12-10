p = '.agent/splice4.py'
s = open(p).read()
old = '''rep(\'\'\'                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
            });\'\'\',
\'\'\'                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
                FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(s_fullscreenPipeline, seconds);
            });\'\'\')'''
new = '''rep(\'\'\'                double seconds = [[[note userInfo] objectForKey:@"seconds"] doubleValue];
                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
            });\'\'\',
\'\'\'                double seconds = [[[note userInfo] objectForKey:@"seconds"] doubleValue];
                s_layerTreeBusyUntil.store(leopardNowSeconds() + seconds);
                FFmpegCAGLPresentPipeline::handleFullscreenTransitionOf(s_fullscreenPipeline, seconds);
            });\'\'\')'''
assert s.count(old) == 1, s.count(old)
open(p, 'w').write(s.replace(old, new))
print('fix8 ok')
