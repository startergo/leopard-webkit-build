import sys
p = 'Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
s = open(p).read()
def rep(old, new):
    global s
    assert s.count(old) == 1, (s.count(old), old[:60])
    s = s.replace(old, new)

rep("""    void* m_fullscreenObserver { nullptr };      // NSObject observer token (NSNotificationCenter, blocks API)
    void* m_fullscreenMouseMonitor { nullptr };  // id from +[NSEvent addLocalMonitorForEventsMatchingMask:handler:]
    std::atomic<unsigned> m_fullscreenMouseGeneration { 0 }; // bumps on every mouse event; the idle re-show checks it
    std::atomic<bool> m_fullscreenActive { false };     // direct path owns the picture
    std::atomic<bool> m_fullscreenVisible { false };    // surface window is ordered in
    std::atomic<bool> m_fullscreenQuit { false };       // render thread: stop
    std::atomic<bool> m_fullscreenWake { false };       // render thread: new frame pending
    bool m_fullscreenPathLogged { false };
    RefPtr<Thread> m_fullscreenThread;
    Lock m_fullscreenLock;                // guards the wait below and the surface size
    double m_fullscreenWidth { 0 };       // render thread: size of the surface view (points)
    double m_fullscreenHeight { 0 };
    Condition m_fullscreenWakeCondition;
""", """    void installFullscreenMouseMonitor();
    void removeFullscreenMouseMonitor();
    void teardownFullscreenSurface();

    void* m_fullscreenObserver { nullptr };      // FFmpegFullscreenTransitionObserver* (retained; registered with NSNotificationCenter)
    void* m_fullscreenMouseMonitor { nullptr };  // id from +[NSEvent addLocalMonitorForEventsMatchingMask:handler:]
    std::atomic<unsigned> m_fullscreenMouseGeneration { 0 }; // bumps on every mouse event; the idle re-show checks it
    std::atomic<bool> m_fullscreenActive { false };     // direct path owns the picture
    std::atomic<bool> m_fullscreenVisible { false };    // surface window is ordered in
    std::atomic<bool> m_fullscreenHidden { false };     // mouse moved: the page's controls are being shown, surface ordered out
    std::atomic<bool> m_fullscreenQuit { false };       // render thread: stop
    std::atomic<bool> m_fullscreenWake { false };       // render thread: new frame pending
    std::atomic<bool> m_fullscreenPendingPresent { false }; // render thread -> main: a frame was drawn, show the surface
    bool m_fullscreenDirectDecided { false };           // escape hatch read once
    bool m_fullscreenDirectEnabledFlag { true };
    bool m_fullscreenPathLogged { false };
    bool m_fullscreenPathLoggedDirect { false };
    RefPtr<Thread> m_fullscreenThread;
    Lock m_fullscreenLock;                // guards the wait below and the surface size
    unsigned m_fullscreenWidth { 0 };     // main thread: size of the surface view (points); read by the render thread under the lock
    unsigned m_fullscreenHeight { 0 };
    Condition m_fullscreenWakeCondition;
""")
rep("""    void fullscreenMouseIdleTimerFired();
""", """    void fullscreenMouseIdleTimerFired(unsigned generation); // main thread, 2.5 s after the last mouse event
""")
rep("""    void* m_fullscreenRenderer { nullptr };      // FFmpegCAGLRenderer* (owned, retained)
""", """    void* m_fullscreenRenderer { nullptr };      // FFmpegCAGLRenderer* (owned, retained; own GL objects, bound to the surface context)
""")
open(p, 'w').write(s)
print("ok")
