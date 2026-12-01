// webprobe: headless-ish WebKitLegacy page probe for Snow Leopard (run with DYLD_FRAMEWORK_PATH=<our frameworks>).
// usage: webprobe <url-or-file> [js-expression] [timeout-seconds]
// Loads the page in an offscreen WebView, waits for load (or timeout), evaluates the JS expression (polling while it
// is empty/undefined, for async module results)
// (default: a JSON summary of stylesheets/rules/errors) and prints the result to stdout.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
static BOOL gDone = NO;
@interface Probe : NSObject @end
@implementation Probe
- (void)webView:(WebView *)s didFinishLoadForFrame:(WebFrame *)f { if (f == [s mainFrame]) gDone = YES; }
- (void)webView:(WebView *)s didFailLoadWithError:(NSError *)e forFrame:(WebFrame *)f { if (f == [s mainFrame]) { fprintf(stderr, "load failed: %s\n", [[e description] UTF8String]); gDone = YES; } }
- (void)webView:(WebView *)s didFailProvisionalLoadWithError:(NSError *)e forFrame:(WebFrame *)f { [self webView:s didFailLoadWithError:e forFrame:f]; }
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
    WebView *wv = [[WebView alloc] initWithFrame:NSMakeRect(0,0,1280,1024) frameName:nil groupName:nil];
    [w setContentView:wv];
    Probe *p = [[Probe alloc] init]; [wv setFrameLoadDelegate:p]; [wv setUIDelegate:p];
    [[wv mainFrame] loadRequest:[NSURLRequest requestWithURL:url]];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!gDone && [end timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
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
    if (!gDone) fprintf(stderr, "timeout after %.0fs (result taken anyway)\n", timeout);
  }
  [pool drain];
  return 0;
}
