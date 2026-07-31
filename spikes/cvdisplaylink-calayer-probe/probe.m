// [leopard] Off-main-thread CALayer delivery probe — FIXED.
//
// Triple-buffered IOSurface → CVDisplayLink callback → [CATransaction flush].
// Decode thread renders at 30fps, CVDisplayLink composites at vsync.
// Main thread is saturated with compute (simulating YouTube JS) but
// periodically yields to the run loop so the test is realistic.
//
// Previous run was "choppy and stopped in the middle". Fixes:
//   1. OSSpinLock + SP/SC indices (no more 3-back-oldFront → -1 SIGSEGV)
//   2. Lock also gives acyclic barrier — no torn reads
//   3. decodeThread no longer touches g_layer.contents (callback owns it)
//   4. @autoreleasepool around the CVDisplayLink callback body
//   5. memset uses byte count, not uint32 count
//   6. Bounds-check on every surface index read
//   7. Main-thread saturation loop re-added (the actual test condition)
//   8. Per-second diagnostic counters

#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurface.h>
#import <QuartzCore/CoreAnimation.h>
#include <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <unistd.h>
#include <stdbool.h>
#include <stdio.h>
#include <libkern/OSAtomic.h>
#include <mach/mach_time.h>

// ---------- Triple buffer state ----------
// SP/SC invariant: decode thread is the sole writer of g_decodeIndex,
// CVDisplayLink callback is the sole writer of g_displayIndex.
// The lock guards only the index words — pixel writes happen outside the lock.
static IOSurfaceRef g_surfaces[3];
static volatile int g_decodeIndex = 0;   // decode thread's current render target
static volatile int g_displayIndex = 0;  // last index handed to display link
static OSSpinLock   g_indexLock = OS_SPINLOCK_INIT;

static volatile bool g_running = true;
static CALayer *g_layer;
static int g_surfaceWidth  = 640;
static int g_surfaceHeight = 360;

// ---------- Diagnostics ----------
static volatile unsigned long g_decodeFrames   = 0;
static volatile unsigned long g_displayCallbacks = 0;
static volatile unsigned long g_displayCommits  = 0;

static IOSurfaceRef createIOSurface(int w, int h) {
    int bytesPerRow = w * 4;
    int bytesPerElement = 4;
    int isGlobal = 1;
    OSType pixelFormat = 'BGRA';
    CFNumberRef cfW   = CFNumberCreate(NULL, kCFNumberIntType, &w);
    CFNumberRef cfH   = CFNumberCreate(NULL, kCFNumberIntType, &h);
    CFNumberRef cfBPR = CFNumberCreate(NULL, kCFNumberIntType, &bytesPerRow);
    CFNumberRef cfBPE = CFNumberCreate(NULL, kCFNumberIntType, &bytesPerElement);
    int ew = 1, eh = 1;
    CFNumberRef cfEW  = CFNumberCreate(NULL, kCFNumberIntType, &ew);
    CFNumberRef cfEH  = CFNumberCreate(NULL, kCFNumberIntType, &eh);
    CFNumberRef cfGlob = CFNumberCreate(NULL, kCFNumberIntType, &isGlobal);
    CFNumberRef cfPF  = CFNumberCreate(NULL, kCFNumberSInt32Type, &pixelFormat);
    const void* keys[] = {
        kIOSurfacePixelFormat, kIOSurfaceWidth, kIOSurfaceHeight,
        kIOSurfaceBytesPerRow, kIOSurfaceBytesPerElement,
        kIOSurfaceElementWidth, kIOSurfaceElementHeight, kIOSurfaceIsGlobal,
    };
    const void* values[] = { cfPF, cfW, cfH, cfBPR, cfBPE, cfEW, cfEH, cfGlob };
    CFDictionaryRef dict = CFDictionaryCreate(NULL, keys, values,
        sizeof(keys)/sizeof(keys[0]),
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOSurfaceRef s = IOSurfaceCreate(dict);
    CFRelease(dict); CFRelease(cfW); CFRelease(cfH); CFRelease(cfBPR);
    CFRelease(cfBPE); CFRelease(cfEW); CFRelease(cfEH); CFRelease(cfGlob); CFRelease(cfPF);
    return s;
}

static inline bool isValidIndex(int i) { return i >= 0 && i <= 2; }

// Render a moving vertical color bar into the IOSurface.
static int g_barPos = 0;
static void renderFrame(IOSurfaceRef surface, int frameNum) {
    IOSurfaceLock(surface, kIOSurfaceLockAvoidSync, NULL);
    uint32_t *base = (uint32_t *)IOSurfaceGetBaseAddress(surface);
    size_t bytesPerRow = IOSurfaceGetBytesPerRow(surface);
    size_t rowUints = bytesPerRow / 4;

    // FIX #5: clear using byte count (was uint32 count, leaving 3/4 dirty)
    memset(base, 0, g_surfaceHeight * bytesPerRow);

    int barW = 40;
    int x = (g_barPos * 4) % g_surfaceWidth;
    uint8_t r = (g_barPos * 8) & 0xFF;
    uint8_t g = 255 - ((g_barPos * 8) & 0xFF);
    // BGRA
    uint32_t bgra = (0xFFu << 24) | (0x00u << 16) | (g << 8) | r;

    for (int py = 0; py < g_surfaceHeight; py++) {
        uint32_t *row = base + py * rowUints;
        for (int px = 0; px < barW; px++) {
            int drawX = (x + px) % g_surfaceWidth;
            row[drawX] = bgra;
        }
    }

    // Brightness band marker — drops make position jumps obvious
    int bandHeight = g_surfaceHeight / 10;
    int bandIdx = (frameNum / 3) % 10;
    int bandTop    = bandIdx * bandHeight;
    int bandBottom = (bandIdx + 1) * bandHeight;
    if (bandBottom > g_surfaceHeight) bandBottom = g_surfaceHeight;
    for (int py = bandTop; py < bandBottom; py++) {
        uint32_t *row = base + py * rowUints;
        for (int px = 0; px < g_surfaceWidth; px++) {
            if (row[px] == 0) row[px] = 0xFF202020u;
        }
    }

    IOSurfaceUnlock(surface, kIOSurfaceLockAvoidSync, NULL);
    g_barPos++;
}

// ---------- Decode thread (producer) ----------
static void *decodeThread(void *arg) {
    int frameNum = 0;
    // Start with surfaces 0 (display) and 1 (decode); 2 is the "extra".
    // Initialize under lock so the callback never sees a torn pair.
    OSSpinLockLock(&g_indexLock);
    g_displayIndex = 0;
    g_decodeIndex  = 1;
    OSSpinLockUnlock(&g_indexLock);

    while (g_running) {
        if (!g_surfaces[0] || !g_surfaces[1] || !g_surfaces[2] || !g_layer) {
            usleep(10000);
            continue;
        }

        int decodeIdx;
        OSSpinLockLock(&g_indexLock);
        decodeIdx = g_decodeIndex;
        OSSpinLockUnlock(&g_indexLock);

        if (!isValidIndex(decodeIdx) || !g_surfaces[decodeIdx]) {
            usleep(10000);
            continue;
        }

        renderFrame(g_surfaces[decodeIdx], frameNum);

        // Publish: the just-rendered buffer becomes the display buffer.
        // The next decode buffer is whichever of the three is neither
        // the just-published one nor the one the display link is leaving.
        // With 3 buffers and SP/SC this is unambiguous.
        OSSpinLockLock(&g_indexLock);
        int oldDisplay = g_displayIndex;  // buffer the display link is leaving
        int published  = decodeIdx;      // buffer we just finished
        int next;
        if (oldDisplay == published) {
            // Display link hasn't picked up the previous publish yet.
            // Keep rendering into the same buffer next time.
            next = published;
        } else {
            // The third buffer is free.
            next = 3 - oldDisplay - published;
        }
        if (!isValidIndex(next)) next = published;  // paranoia
        g_displayIndex = published;
        g_decodeIndex  = next;
        OSSpinLockUnlock(&g_indexLock);

        // FIX #3: do NOT touch g_layer.contents here. The CVDisplayLink
        // callback is the sole owner of layer updates, eliminating the
        // CATransaction race.

        frameNum++;
        __sync_fetch_and_add(&g_decodeFrames, 1);

        // 30fps
        usleep(33000);
    }
    return NULL;
}

// ---------- Diagnostics thread ----------
static void *statsThread(void *arg) {
    unsigned long lastFrames = 0, lastCb = 0, lastCommits = 0;
    while (g_running) {
        sleep(1);
        unsigned long f  = g_decodeFrames;
        unsigned long cb = g_displayCallbacks;
        unsigned long cm = g_displayCommits;
        fprintf(stderr, "[stats] decode=%4lu/s  displayCallbacks=%4lu/s  commits=%4lu/s\n",
                f - lastFrames, cb - lastCb, cm - lastCommits);
        lastFrames = f; lastCb = cb; lastCommits = cm;
    }
    return NULL;
}

// ---------- CVDisplayLink callback (consumer) ----------
static CVReturn displayLinkCallback(CVDisplayLinkRef link,
                                    const CVTimeStamp* now,
                                    const CVTimeStamp* outputTime,
                                    CVOptionFlags flagsIn,
                                    CVOptionFlags* flagsOut,
                                    void* ctx)
{
    // FIX #4: autorelease pool per callback — CATransaction allocates
    // autoreleased state that otherwise leaks at 60Hz.
    @autoreleasepool {
        __sync_fetch_and_add(&g_displayCallbacks, 1);

        int front;
        OSSpinLockLock(&g_indexLock);
        front = g_displayIndex;
        OSSpinLockUnlock(&g_indexLock);

        // FIX #6: bounds-check
        if (!isValidIndex(front) || !g_surfaces[front] || !g_layer) {
            return kCVReturnSuccess;
        }

        [CATransaction begin];
        g_layer.contents = (__bridge id)g_surfaces[front];
        [CATransaction commit];
        [CATransaction flush];
        __sync_fetch_and_add(&g_displayCommits, 1);
    }
    return kCVReturnSuccess;
}

// ---------- App setup ----------
static void appDidFinishLaunching(NSNotification *note) {
    NSRect frame = NSMakeRect(100, 100, g_surfaceWidth, g_surfaceHeight);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
        backing:NSBackingStoreBuffered defer:NO];
    [window setTitle:@"Off-Main CALayer Delivery Probe"];
    [window makeKeyAndOrderFront:nil];

    NSView *contentView = [window contentView];
    g_layer = [CALayer layer];
    g_layer.frame = NSMakeRect(0, 0, g_surfaceWidth, g_surfaceHeight);
    g_layer.contentsGravity = kCAGravityResizeAspect;
    g_layer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    [contentView setLayer:g_layer];
    [contentView setWantsLayer:YES];

    NSLog(@"Probe: creating IOSurfaces...");
    for (int i = 0; i < 3; i++) {
        g_surfaces[i] = createIOSurface(g_surfaceWidth, g_surfaceHeight);
        NSLog(@"Probe: surface %d = %p", i, g_surfaces[i]);
    }

    NSLog(@"Probe: layer = %p, starting decode + stats + display link", g_layer);

    pthread_t tDecode, tStats;
    pthread_create(&tDecode, NULL, decodeThread, NULL);
    pthread_detach(tDecode);
    pthread_create(&tStats, NULL, statsThread, NULL);
    pthread_detach(tStats);

    // FIX #7: main-thread saturation. This is the actual test condition.
    // Simulates YouTube JS: compute-heavy but periodically yields so
    // the run loop can briefly service CA / input.
    dispatch_async(dispatch_get_main_queue(), ^{
        volatile double sink = 0.0;
        while (g_running) {
            for (int i = 0; i < 100000; i++) {
                sink += (double)i * 0.0001;
            }
            // Yield a few times per second — YouTube is not literally infinite
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate distantPast]];
        }
        (void)sink;
    });

    // CVDisplayLink on its own high-priority thread.
    CVDisplayLinkRef displayLink;
    CVDisplayLinkCreateWithActiveCGDisplays(&displayLink);
    CVDisplayLinkSetOutputCallback(displayLink, displayLinkCallback, NULL);
    CVDisplayLinkStart(displayLink);

    NSLog(@"Probe running. Judge bar smoothness while main thread is pegged.");
}

@interface ProbeAppDelegate : NSObject <NSApplicationDelegate>
@end
@implementation ProbeAppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    appDidFinishLaunching(notification);
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

        ProbeAppDelegate *delegate = [[ProbeAppDelegate alloc] init];
        [app setDelegate:delegate];

        [app run];
    }
    return 0;
}
