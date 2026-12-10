p='Source/WebCore/platform/graphics/ffmpeg/FFmpegCAGLPresentPipeline.h'
s=open(p).read()
start=s.index("    // --- Direct OpenGL fullscreen surface")
end=s.index("    RetainPtr<CALayer> m_layer;")
new='''    // --- Direct OpenGL fullscreen surface (implementation in the .mm; all ObjC is held as void*) ---
    // All of these except fullscreenRenderLoop()/fullscreenWakeRenderThread() must be called on the main thread.
    bool fullscreenDirectEnabled(const char** reason);
    static void noteFullscreenPipeline(FFmpegCAGLPresentPipeline*); // main thread: the layer-tree observer's target
    static void handleFullscreenTransitionOf(FFmpegCAGLPresentPipeline*, double busySeconds); // any thread, forwards to main
    void handleFullscreenTransition(double busySeconds);
    double m_fullscreenExitedAt { 0 };                // monotonic seconds of the last exit (tells exit-finish from enter-finish)
    void fullscreenFindAndEnter();                    // finds the fullscreen window in [NSApp windows] and enters
    void exitFullscreenDisplay();
    void noteFullscreenPath(bool direct, const char* reason);
    bool createFullscreenSurface(void* parentWindow); // NSWindow*
    bool startFullscreenRenderThread();
    void stopFullscreenRenderThread();
    void fullscreenMouseMoved();                      // local NSEvent monitor: hide the surface while the mouse moves
    void fullscreenMouseIdleTimerFired();             // 2.5 s after the last mouse event: show it again
    void cancelFullscreenIdleReveal();
    void fullscreenWakeRenderThread();                // any thread
    void fullscreenRenderLoop();                      // render thread body
    void fullscreenDidDraw();                         // main thread, after a frame was drawn to the surface
    void installFullscreenMouseMonitor();
    void removeFullscreenMouseMonitor();
    void teardownFullscreenSurface();

    void* m_fullscreenWindow { nullptr };        // FFmpegFullscreenSurfaceWindow* (owned, retained)
    void* m_fullscreenGLContext { nullptr };     // NSOpenGLContext* (owned, retained)
    void* m_fullscreenRenderer { nullptr };      // FFmpegCAGLRenderer* (owned, retained; own GL objects, bound to the surface context)
    void* m_fullscreenMouseMonitor { nullptr };  // id from +[NSEvent addLocalMonitorForEventsMatchingMask:handler:]
    void* m_fullscreenIdleToken { nullptr };     // FFmpegFullscreenIdleToken* (owned, retained): cancels the pending re-show
    std::atomic<bool> m_fullscreenActive { false };     // direct path owns the picture
    std::atomic<bool> m_fullscreenVisible { false };    // surface window is ordered in
    std::atomic<bool> m_fullscreenHidden { false };     // mouse moved: the page's controls are being shown, surface ordered out
    std::atomic<bool> m_fullscreenQuit { false };       // render thread: stop
    std::atomic<bool> m_fullscreenWake { false };       // render thread: new frame pending
    std::atomic<bool> m_fullscreenPendingPresent { false }; // render thread -> main: a frame was drawn, show the surface
    RefPtr<Thread> m_fullscreenThread;
    Lock m_fullscreenLock;                // guards the wait below and the surface size
    Condition m_fullscreenWakeCondition;
    unsigned m_fullscreenWidth { 0 };     // main thread: size of the surface view (points); read by the render thread under the lock
    unsigned m_fullscreenHeight { 0 };
    bool m_fullscreenPathLogged { false };
    bool m_fullscreenPathLoggedDirect { false };

'''
s=s[:start]+new+s[end:]
open(p,'w').write(s)
