// webprobe: headless-ish WebKitLegacy page probe for Snow Leopard (run with DYLD_FRAMEWORK_PATH=<our frameworks>).
// usage: webprobe <url-or-file> [js-expression] [timeout-seconds]
// Loads the page in an offscreen WebView, waits for load (or timeout), evaluates the JS expression (polling while it
// is empty/undefined, for async module results)
// (default: a JSON summary of stylesheets/rules/errors) and prints the result to stdout.
// WEBPROBE_SNAP=<file.png>: after evaluating, also render the view (software path, cacheDisplayInRect) to a PNG.
// WEBPROBE_SCROLL=<y>: scroll the page to y before the snapshot.
// WEBPROBE_PRELUDE=<file.js>: inject this script at document start into every frame of the real page (user script,
//   page world) - e.g. to install window.onerror / unhandledrejection collectors before any site script runs.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
@interface WebScriptWorld : NSObject
+ (WebScriptWorld *)standardWorld;
@end
@interface WebView (WebProbePrivate)
+ (void)_addUserScriptToGroup:(NSString *)groupName world:(WebScriptWorld *)world source:(NSString *)source url:(NSURL *)url whitelist:(NSArray *)whitelist blacklist:(NSArray *)blacklist injectionTime:(int)injectionTime injectedFrames:(int)injectedFrames;
@end
static BOOL gDone = NO;
@interface Probe : NSObject @end
@implementation Probe
- (void)webView:(WebView *)s didFinishLoadForFrame:(WebFrame *)f { if (f == [s mainFrame]) gDone = YES; }
- (void)webView:(WebView *)s didFailLoadWithError:(NSError *)e forFrame:(WebFrame *)f { if (f == [s mainFrame]) { fprintf(stderr, "load failed: %s\n", [[e description] UTF8String]); gDone = YES; } }
- (void)webView:(WebView *)s didFailProvisionalLoadWithError:(NSError *)e forFrame:(WebFrame *)f { [self webView:s didFailLoadWithError:e forFrame:f]; }
- (void)webView:(WebView *)s didStartProvisionalLoadForFrame:(WebFrame *)f { if (f == [s mainFrame] && getenv("WEBPROBE_NAVLOG")) fprintf(stderr, "navlog: provisional %s\n", [[[[[f provisionalDataSource] request] URL] absoluteString] UTF8String]); }
- (void)webView:(WebView *)s didReceiveServerRedirectForProvisionalLoadForFrame:(WebFrame *)f { if (f == [s mainFrame] && getenv("WEBPROBE_NAVLOG")) fprintf(stderr, "navlog: server redirect -> %s\n", [[[[[f provisionalDataSource] request] URL] absoluteString] UTF8String]); }
- (void)webView:(WebView *)s willPerformClientRedirectToURL:(NSURL *)u delay:(NSTimeInterval)d fireDate:(NSDate *)fd forFrame:(WebFrame *)f { if (f == [s mainFrame] && getenv("WEBPROBE_NAVLOG")) fprintf(stderr, "navlog: client redirect -> %s (delay %.1f)\n", [[u absoluteString] UTF8String], d); }
- (void)webView:(WebView *)s didCommitLoadForFrame:(WebFrame *)f { if (f == [s mainFrame] && getenv("WEBPROBE_NAVLOG")) fprintf(stderr, "navlog: commit %s\n", [[[[[f dataSource] request] URL] absoluteString] UTF8String]); }
- (void)webView:(WebView *)s addMessageToConsole:(NSDictionary *)m { fprintf(stderr, "console: %s (line %s)\n", [[[m objectForKey:@"message"] description] UTF8String], [[[m objectForKey:@"lineNumber"] description] UTF8String]); }
@end
int main(int argc, char **argv) {
  NSAutoreleasePool *pool = [NSAutoreleasePool new]; {
    if (argc < 2) { fprintf(stderr, "usage: webprobe <url|file> [js] [timeout]\n"); return 2; }
    [NSApplication sharedApplication];
    NSString *arg = [NSString stringWithUTF8String:argv[1]];
    NSURL *url = [arg hasPrefix:@"http"] || [arg hasPrefix:@"file:"] ? [NSURL URLWithString:arg] : [NSURL fileURLWithPath:arg];
    NSString *js = argc > 2 ? [NSString stringWithUTF8String:argv[2]] :
      @"(function(){var s=document.styleSheets,r=0,list=[];for(var i=0;i<s.length;i++){var n=0;try{n=s[i].cssRules?s[i].cssRules.length:-1}catch(e){n=-2}r+=n>0?n:0;list.push((s[i].href||'inline').split('/').pop()+':'+n)}return JSON.stringify({title:document.title,sheets:s.length,rules:r,list:list})})()";
    double timeout = argc > 3 ? atof(argv[3]) : 30;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1280,1024) styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    const char *prelude = getenv("WEBPROBE_PRELUDE");
    if (prelude) {
      NSString *src = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:prelude] encoding:NSUTF8StringEncoding error:nil];
      if (src) [WebView _addUserScriptToGroup:@"webprobe" world:[WebScriptWorld standardWorld] source:src url:nil whitelist:nil blacklist:nil injectionTime:0 /* WebInjectAtDocumentStart */ injectedFrames:0 /* WebInjectInAllFrames */];
    }
    WebView *wv = [[WebView alloc] initWithFrame:NSMakeRect(0,0,1280,1024) frameName:nil groupName:@"webprobe"];
    [w setContentView:wv];
    // WEBPROBE_SAFARI_PREFS=1: page cache on (Safari enables the back/forward cache; WebView's default leaves it off).
    if (getenv("WEBPROBE_SAFARI_PREFS")) { WebPreferences *pr = [[WebPreferences alloc] initWithIdentifier:@"webprobe-safari"]; [pr setUsesPageCache:YES]; [wv setPreferences:pr]; [[wv backForwardList] setPageCacheSize:3]; [WebView _setCacheModel:WebCacheModelPrimaryWebBrowser]; }
    if (getenv("WEBPROBE_UA")) [wv setCustomUserAgent:[NSString stringWithUTF8String:getenv("WEBPROBE_UA")]];
    if (getenv("WEBPROBE_APPNAME")) [wv setApplicationNameForUserAgent:[NSString stringWithUTF8String:getenv("WEBPROBE_APPNAME")]];
    Probe *p = [[Probe alloc] init]; [wv setFrameLoadDelegate:p]; [wv setUIDelegate:p];
    // WEBPROBE_SHOW=1: put the window on screen (visibilityState=visible, rAF and animations run).
    if (getenv("WEBPROBE_SHOW")) { [w setLevel:NSFloatingWindowLevel]; [w orderFrontRegardless]; }
    // WEBPROBE_SCREEN=1 (with WEBPROBE_SHOW): window covers the whole main screen, above the menu bar.
    // WEBPROBE_ACTIVATE=1: become a regular, frontmost app (so a fullscreen window is not ordered behind other apps').
    if (getenv("WEBPROBE_ACTIVATE")) { [NSApp setActivationPolicy:0 /* NSApplicationActivationPolicyRegular */]; [NSApp activateIgnoringOtherApps:YES]; [w makeKeyAndOrderFront:nil]; }
    if (getenv("WEBPROBE_SCREEN")) { NSRect f = [[NSScreen mainScreen] frame]; [w setFrame:f display:YES]; [wv setFrame:NSMakeRect(0,0,f.size.width,f.size.height)]; [w setLevel:NSMainMenuWindowLevel + 1]; }
    [[wv mainFrame] loadRequest:[NSURLRequest requestWithURL:url]];
    // WEBPROBE_CLICK="<seconds> <x> <y>": after that delay, deliver a real mouse click at window point (x, y from the
    // top-left), so the page gets a user gesture (e.g. a click handler that calls webkitRequestFullscreen()).
    const char *click = getenv("WEBPROBE_CLICK");
    if (click) {
      double delay = 0, cx = 0, cy = 0; sscanf(click, "%lf %lf %lf", &delay, &cx, &cy);
      NSDate *at = [NSDate dateWithTimeIntervalSinceNow:delay];
      while ([at timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      [w makeKeyWindow];
      NSPoint pt = NSMakePoint(cx, [wv frame].size.height - cy);
      for (int i = 0; i < 2; i++) {
        NSEvent *e = [NSEvent mouseEventWithType:i ? NSLeftMouseUp : NSLeftMouseDown location:pt modifierFlags:0 timestamp:[[NSProcessInfo processInfo] systemUptime]
          windowNumber:[w windowNumber] context:nil eventNumber:0 clickCount:1 pressure:i ? 0 : 1];
        [w sendEvent:e];
      }
      fprintf(stderr, "webprobe: clicked at %.0f,%.0f\n", cx, cy);
    }
    // WEBPROBE_MOVE="<seconds after the click> <count>": then post <count> mouse-moved events, 50 ms apart, through
    // the application event queue (so local event monitors see them), e.g. to reveal a page's fullscreen controls.
    const char *move = getenv("WEBPROBE_MOVE");
    if (move) {
      double delay = 0; int count = 0; sscanf(move, "%lf %d", &delay, &count);
      NSDate *at = [NSDate dateWithTimeIntervalSinceNow:delay];
      while ([at timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      for (int i = 0; i < count; i++) {
        NSWindow *kw = [NSApp keyWindow] ? [NSApp keyWindow] : w;
        NSEvent *e = [NSEvent mouseEventWithType:NSMouseMoved location:NSMakePoint(300 + 10 * i, 300) modifierFlags:0 timestamp:[[NSProcessInfo processInfo] systemUptime]
          windowNumber:[kw windowNumber] context:nil eventNumber:0 clickCount:0 pressure:0];
        [NSApp postEvent:e atStart:NO];
        NSDate *next = [NSDate dateWithTimeIntervalSinceNow:0.05];
        NSEvent *ev;
        while ((ev = [NSApp nextEventMatchingMask:NSAnyEventMask untilDate:next inMode:NSDefaultRunLoopMode dequeue:YES]))
          [NSApp sendEvent:ev];
      }
      fprintf(stderr, "webprobe: posted %d mouse moves\n", count);
    }
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!gDone && [end timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    // WEBPROBE_NAV="<seconds> <url>": after the first load, wait, then navigate natively the way an
    // address bar does (-[WebFrame loadRequest:]) and wait for that load; prints timing to stderr.
    const char *nav = getenv("WEBPROBE_NAV");
    if (nav) {
      double after = atof(nav); const char *sp = strchr(nav, ' ');
      NSDate *t0 = [NSDate dateWithTimeIntervalSinceNow:after];
      while ([t0 timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      gDone = 0; NSDate *start = [NSDate date];
      fprintf(stderr, "nav: loadRequest %s\n", sp ? sp + 1 : "?");
      [[wv mainFrame] loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithUTF8String:sp ? sp + 1 : "about:blank"]]]];
      NSDate *navEnd = [NSDate dateWithTimeIntervalSinceNow:timeout];
      while (!gDone && [navEnd timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
      fprintf(stderr, "nav: %s after %.1fs, provisional=%s committed url=%s\n", gDone ? "finished" : "NOT finished", -[start timeIntervalSinceNow],
        [[[[[wv mainFrame] provisionalDataSource] request] URL] absoluteString].UTF8String ?: "-",
        [[[[[wv mainFrame] dataSource] request] URL] absoluteString].UTF8String ?: "-");
    }
    NSDate *settle = [NSDate dateWithTimeIntervalSinceNow:2];
    while ([settle timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    // Async results (module scripts, dynamic import()): poll until the expression is non-empty and not
    // "undefined", for up to another <timeout> seconds.
    NSString *out = [wv stringByEvaluatingJavaScriptFromString:js];
    NSDate *pollEnd = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while ((!out || [out length] == 0 || [out isEqualToString:@"undefined"]) && [pollEnd timeIntervalSinceNow] > 0) {
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
      out = [wv stringByEvaluatingJavaScriptFromString:js];
    }
    printf("%s\n", [out UTF8String] ?: "(null)");
    const char *snap = getenv("WEBPROBE_SNAP");
    if (snap) {
      const char *sy = getenv("WEBPROBE_SCROLL");
      if (sy) [wv stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"window.scrollTo(0,%s)", sy]];
      NSDate *t = [NSDate dateWithTimeIntervalSinceNow:1];
      while ([t timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
      NSBitmapImageRep *rep = [wv bitmapImageRepForCachingDisplayInRect:[wv bounds]];
      [wv cacheDisplayInRect:[wv bounds] toBitmapImageRep:rep];
      [[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:[NSString stringWithUTF8String:snap] atomically:YES];
      fprintf(stderr, "snapshot: %s\n", snap);
    }
    if (!gDone) fprintf(stderr, "timeout after %.0fs (result taken anyway)\n", timeout);
  }
  [pool drain];
  return 0;
}
