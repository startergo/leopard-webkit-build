import sys
p = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.mm'
s = open(p).read()

def rep(old, new, count=1):
    global s
    assert s.count(old) == count, (s.count(old), old[:90])
    s = s.replace(old, new)

# A. After the timing scope-exit: call the shared core; clear when it drew nothing (layer path only).
rep("""            drawCount = 0; drawSumMs = drawMaxMs = 0;
        }
    });
    // CoreAnimation gives the layer a NEW context""", """            drawCount = 0; drawSumMs = drawMaxMs = 0;
        }
    });
    if (![self renderCurrentFrameInCGLContext:glContext bounds:bounds])
        glClear(GL_COLOR_BUFFER_BIT); // no frame (or unsupported): black, not the previous frame's leftovers
}

// Shared by the layer path (above) and the direct fullscreen surface (below): binds the context, rebuilds the
// per-context GL objects when CoreAnimation handed the layer a new context, uploads and draws the current frame with
// the letterbox bars cleared only when the frame leaves them. Returns NO when nothing was drawn (no frame yet, or an
// unsupported pixel format): the caller decides what to clear. Does not flush or swap.
- (BOOL)renderCurrentFrameInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds
{
    CGLSetCurrentContext(glContext);
    // CoreAnimation gives the layer a NEW context""")

# B. No frame -> NO.
rep("""            sarDen = m_sampleAspectRatioDenominator;
        }
    }
    if (!frame)
        return;

    bool drawn = false;""", """            sarDen = m_sampleAspectRatioDenominator;
        }
    }
    if (!frame)
        return NO;

    bool drawn = false;""")

# C. Tail: no clear here (the caller decides); return the flag.
rep("""                centre[0], centre[1], centre[2], centre[3]);
        }
    }
    if (!drawn)
        glClear(GL_COLOR_BUFFER_BIT);
}""", """                centre[0], centre[1], centre[2], centre[3]);
        }
    }
    return drawn;
}""")

# D. Category declaration + implementation: the fullscreen surface's entry point.
rep("""@interface FFmpegCAGLRenderer (FullscreenSurface)
- (BOOL)drawFullscreenInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds;
@end
""", """@interface FFmpegCAGLRenderer (FullscreenSurface)
- (BOOL)drawFullscreenInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds;
@end

@implementation FFmpegCAGLRenderer (FullscreenSurface)

// Render thread, context locked by the caller. Same program, textures, colour conversion and letterboxing as the layer.
- (BOOL)drawFullscreenInCGLContext:(CGLContextObj)glContext bounds:(CGRect)bounds
{
    return [self renderCurrentFrameInCGLContext:glContext bounds:bounds];
}

@end
""")

open(p, 'w').write(s)
print("ok")
