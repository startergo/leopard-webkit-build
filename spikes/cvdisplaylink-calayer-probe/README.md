# CVDisplayLink + CATransaction probe (10.6.8)

**Verdict (2026-07-30): SMOOTH.** Off-main-thread CA delivery is viable on
10.6.8 via the path `decode thread → IOSurface triple buffer → CVDisplayLink
callback → [CATransaction flush]`. The moving color bar animates smoothly at
~30fps decode / ~60Hz vsync while the main run loop is saturated with
compute (simulating YouTube JS). Confirmed by user visual judgement on the
macmini display.

## What this decides

- **SMOOTH (observed):** The FFmpeg backend's presentation path is worth
  building. The pipeline above is the target — no main-thread involvement in
  frame delivery, no CA run-loop dependency.
- **Static / slideshow:** would have meant 10.6 CA is structurally
  main-thread-bound, and the next investigation would be PowerFox-style
  direct GL-to-NSView bypassing CALayer entirely.

## How to run

```sh
# Build (host, against 10.6 SDK)
SDK="/Users/macbookpro/leopard-webkit-build/sdk/MacOSX-SDKs/MacOSX10.6.sdk"
clang -arch x86_64 -mmacosx-version-min=10.6 -isysroot "$SDK" \
  -framework Cocoa -framework IOSurface -framework QuartzCore -framework CoreVideo \
  probe.m -o probe

# Deploy + run (target 10.6.8)
scp probe macmini:/tmp/probe
ssh macmini 'arch -x86_64 /tmp/probe > /tmp/probe.log 2>&1 &'
# Tail stats:
ssh macmini 'tail -f /tmp/probe.log'
# Expect: decode=~30/s  displayCallbacks=~60/s  commits=~60/s
```

## What was fixed (vs the choppiness+crash version)

1. **OSSpinLock + SP/SC indices** replaced the `3 - back - oldFront`
   arithmetic that produced `-1` and crashed `g_surfaces[-1]` (the "stopped
   in the middle" SIGSEGV).
2. Lock also provides a barrier — eliminated torn reads on the two index
   words.
3. `decodeThread` no longer touches `g_layer.contents`; the CVDisplayLink
   callback is the sole owner of layer updates.
4. `@autoreleasepool` around the CVDisplayLink callback body (it allocates
   autoreleased state per call at 60Hz).
5. `memset` byte count fixed (was in uint32 units, leaving 3/4 of the
   surface dirty — caused smearing).
6. Bounds-check on every surface index read.
7. Main-thread saturation loop re-added — without it the prior "bar moved"
   observation was on an idle main thread and didn't answer the question.
8. Per-second diagnostic counters (`decode`, `displayCallbacks`, `commits`).

## Architecture

```
decode thread (30fps)         CVDisplayLink thread (60Hz vsync)
        |                              |
   renderFrame()                  [CATransaction begin]
        |                          g_layer.contents =
   g_decodeIndex ──lock──>             front IOSurface
   g_displayIndex                 [CATransaction commit]
        |                         [CATransaction flush]
   usleep(33ms)                        |
                                       v
                                  CoreAnimation composites
                                  off the main run loop

Main thread: dispatch_async busy loop, yields via
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate distantPast]]
a few times per second — simulates YouTube JS.
```
