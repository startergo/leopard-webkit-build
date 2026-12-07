// [leopard] Runtime fallbacks for Objective-C methods WebKit 610 calls that 10.6 does not have.
//
// The build-time guards catch missing C symbols, classes and frameworks, but an Objective-C message
// is bound when it is sent: if the SDK we compile against declares a 10.7+ method, the call links
// cleanly and 10.6 throws "unrecognized selector" the first time a page reaches that line (the
// colour-filter crash, +[NSValue valueWithCAColorMatrix:], was one). A sweep of every selector the
// frameworks reference against 10.6's own frameworks found the ones below reachable without a
// respondsToSelector: guard. At load, each is added to its 10.6 class ONLY if the class does not
// already implement it (class_addMethod never replaces), with the closest harmless 10.6 behaviour.
//
// Pure runtime C: no Foundation/AppKit headers (same constraint as leopard_compat.mm). Linked into
// every framework, so the constructor runs more than once; every step is idempotent.
#include <objc/runtime.h>
#include <objc/message.h>
typedef double CGFloat; // x86_64 only (CoreGraphics headers live under ApplicationServices in the 10.6 SDK)
#include <stdbool.h>
#include <string.h>

extern void* _Block_copy(const void*);
extern void _Block_release(const void*);

typedef id (*MsgId)(id, SEL);
typedef id (*MsgIdDouble2)(id, SEL, CGFloat, CGFloat);
typedef id (*MsgIdDouble4)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat);

static Class cls(const char* name) { return (Class)objc_getClass(name); }
static Class meta(const char* name) { Class c = cls(name); return c ? object_getClass((id)c) : Nil; }

static void add(Class c, const char* selector, IMP imp, const char* types)
{
    if (!c)
        return;
    SEL sel = sel_registerName(selector);
    if (class_respondsToSelector(c, sel))
        return;
    class_addMethod(c, sel, imp, types);
}

// --- generic no-ops ---------------------------------------------------------------------------
static id returnNil(id self, SEL _cmd, ...) { (void)self; (void)_cmd; return nil; }
static void doNothing(id self, SEL _cmd, ...) { (void)self; (void)_cmd; }
static BOOL returnNO(id self, SEL _cmd, ...) { (void)self; (void)_cmd; return NO; }
static long returnZero(id self, SEL _cmd, ...) { (void)self; (void)_cmd; return 0; }

// --- NSColor (10.9 / 10.10 / 10.13 class methods) ------------------------------------------
static id calibratedRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    return ((MsgIdDouble4)objc_msgSend)((id)cls("NSColor"), sel_registerName("colorWithCalibratedRed:green:blue:alpha:"), r, g, b, a);
}
static id calibratedWhite(CGFloat w, CGFloat a)
{
    return ((MsgIdDouble2)objc_msgSend)((id)cls("NSColor"), sel_registerName("colorWithCalibratedWhite:alpha:"), w, a);
}
static id colorWithWhiteAlpha(id self, SEL _cmd, CGFloat w, CGFloat a) { (void)self; (void)_cmd; return calibratedWhite(w, a); }
static id findHighlightColor(id s, SEL c) { (void)s; (void)c; return calibratedRGB(1, 1, 0, 1); }
static id systemBlue(id s, SEL c) { (void)s; (void)c; return calibratedRGB(0, 0.478, 1, 1); }
static id systemRed(id s, SEL c) { (void)s; (void)c; return calibratedRGB(1, 0.231, 0.188, 1); }
static id systemGreen(id s, SEL c) { (void)s; (void)c; return calibratedRGB(0.204, 0.780, 0.349, 1); }
static id systemOrange(id s, SEL c) { (void)s; (void)c; return calibratedRGB(1, 0.584, 0, 1); }
static id systemYellow(id s, SEL c) { (void)s; (void)c; return calibratedRGB(1, 0.8, 0, 1); }
static id systemPurple(id s, SEL c) { (void)s; (void)c; return calibratedRGB(0.686, 0.322, 0.871, 1); }
static id systemPink(id s, SEL c) { (void)s; (void)c; return calibratedRGB(1, 0.176, 0.333, 1); }
static id systemBrown(id s, SEL c) { (void)s; (void)c; return calibratedRGB(0.635, 0.518, 0.369, 1); }
static id systemGray(id s, SEL c) { (void)s; (void)c; return calibratedRGB(0.557, 0.557, 0.576, 1); }
static id secondaryLabel(id s, SEL c) { (void)s; (void)c; return calibratedWhite(0, 0.5); }
static id tertiaryLabel(id s, SEL c) { (void)s; (void)c; return calibratedWhite(0, 0.26); }
static id quaternaryLabel(id s, SEL c) { (void)s; (void)c; return calibratedWhite(0, 0.1); }
static id placeholderText(id s, SEL c) { (void)s; (void)c; return calibratedWhite(0, 0.25); }

// --- NSURL +URLByResolvingAliasFileAtURL:options:error: (10.10) ------------------------------
// 10.6 has the bookmark API it is built on: read the alias file's bookmark data and resolve it;
// a plain file (no bookmark data) resolves to itself, as the 10.10 method does.
typedef id (*MsgBookmarkData)(id, SEL, id, id*);
typedef id (*MsgResolveBookmark)(id, SEL, id, unsigned long, id, BOOL*, id*);
static id urlByResolvingAliasFile(id self, SEL _cmd, id url, unsigned long options, id* error)
{
    (void)_cmd;
    if (error)
        *error = nil;
    if (!url)
        return nil;
    id data = ((MsgBookmarkData)objc_msgSend)(self, sel_registerName("bookmarkDataWithContentsOfURL:error:"), url, NULL);
    if (!data)
        return url;
    BOOL stale = NO;
    id resolved = ((MsgResolveBookmark)objc_msgSend)(self, sel_registerName("URLByResolvingBookmarkData:options:relativeToURL:bookmarkDataIsStale:error:"),
        data, options, nil, &stale, error);
    return resolved ? resolved : url;
}

// --- NSHTTPCookieStorage private SPI (10.7+) --------------------------------------------------
// _getCookiesForDomain: -> filter -cookies by domain (".example.com" matches example.com and
// its subdomains). removeCookiesSinceDate: -> 10.6 cookies carry no creation date, so only the
// "everything" request (distantPast / epoch) can be honoured; anything narrower is left alone
// rather than deleting cookies the caller meant to keep.
typedef unsigned long (*MsgCount)(id, SEL);
typedef id (*MsgIndex)(id, SEL, unsigned long);
typedef double (*MsgDouble)(id, SEL);
static id cookiesForDomain(id self, SEL _cmd, id domain)
{
    (void)_cmd;
    id all = ((MsgId)objc_msgSend)(self, sel_registerName("cookies"));
    id result = ((MsgId)objc_msgSend)((id)cls("NSMutableArray"), sel_registerName("array"));
    if (!all || !domain)
        return result;
    id lowerHost = ((MsgId)objc_msgSend)(domain, sel_registerName("lowercaseString"));
    unsigned long count = ((MsgCount)objc_msgSend)(all, sel_registerName("count"));
    for (unsigned long i = 0; i < count; ++i) {
        id cookie = ((MsgIndex)objc_msgSend)(all, sel_registerName("objectAtIndex:"), i);
        id cookieDomain = ((MsgId)objc_msgSend)(((MsgId)objc_msgSend)(cookie, sel_registerName("domain")), sel_registerName("lowercaseString"));
        const char* d = cookieDomain ? ((const char* (*)(id, SEL))objc_msgSend)(cookieDomain, sel_registerName("UTF8String")) : NULL;
        const char* h = lowerHost ? ((const char* (*)(id, SEL))objc_msgSend)(lowerHost, sel_registerName("UTF8String")) : NULL;
        if (!d || !h)
            continue;
        if (*d == '.')
            ++d;
        size_t dl = strlen(d), hl = strlen(h);
        bool match = !strcmp(d, h) || (hl > dl && !strcmp(h + hl - dl, d) && h[hl - dl - 1] == '.');
        if (match)
            ((void (*)(id, SEL, id))objc_msgSend)(result, sel_registerName("addObject:"), cookie);
    }
    return result;
}
static void removeCookiesSinceDate(id self, SEL _cmd, id date)
{
    (void)_cmd;
    double since = date ? ((MsgDouble)objc_msgSend)(date, sel_registerName("timeIntervalSince1970")) : 0;
    if (since > 1)
        return;
    id all = ((MsgId)objc_msgSend)(((MsgId)objc_msgSend)(self, sel_registerName("cookies")), sel_registerName("copy"));
    unsigned long count = all ? ((MsgCount)objc_msgSend)(all, sel_registerName("count")) : 0;
    for (unsigned long i = 0; i < count; ++i)
        ((void (*)(id, SEL, id))objc_msgSend)(self, sel_registerName("deleteCookie:"), ((MsgIndex)objc_msgSend)(all, sel_registerName("objectAtIndex:"), i));
    if (all)
        ((void (*)(id, SEL))objc_msgSend)(all, sel_registerName("release"));
}
// -_initWithCFHTTPCookieStorage: has no 10.6 equivalent: release the allocation and return nil, so
// the non-default (private browsing) cookie paths that use it become no-ops instead of aborting,
// and never fall back to the shared store (which would leak private cookies into it).
static id initWithCFCookieStorage(id self, SEL _cmd, void* storage)
{
    (void)_cmd; (void)storage;
    ((void (*)(id, SEL))objc_msgSend)(self, sel_registerName("release"));
    return nil;
}

// --- NSWindow -beginSheet:completionHandler: (10.9) -----------------------------------------
// Bridge to -[NSApplication beginSheet:modalForWindow:modalDelegate:didEndSelector:contextInfo:];
// the delegate is a stateless class object, the copied block travels in contextInfo.
typedef void (^SheetCompletion)(long);
static void sheetDidEnd(id self, SEL _cmd, id sheet, long returnCode, void* context)
{
    (void)self; (void)_cmd; (void)sheet;
    SheetCompletion completion = (SheetCompletion)context;
    if (completion) {
        completion(returnCode);
        _Block_release((const void*)completion);
    }
}
static void beginSheetCompletion(id self, SEL _cmd, id sheet, SheetCompletion completion)
{
    (void)_cmd;
    id delegate = (id)cls("_LeopardSheetCompletionDelegate"); // registered by the constructor below
    void* context = completion ? _Block_copy((const void*)completion) : NULL;
    id app = ((MsgId)objc_msgSend)((id)cls("NSApplication"), sel_registerName("sharedApplication"));
    ((void (*)(id, SEL, id, id, id, SEL, void*))objc_msgSend)(app, sel_registerName("beginSheet:modalForWindow:modalDelegate:didEndSelector:contextInfo:"),
        sheet, self, delegate, sel_registerName("sheetDidEnd:returnCode:contextInfo:"), context);
}

__attribute__((constructor))
static void leopardInstallSelectorFallbacks(void)
{
    // NSColor
    add(meta("NSColor"), "colorWithWhite:alpha:", (IMP)colorWithWhiteAlpha, "@@:dd");
    add(meta("NSColor"), "findHighlightColor", (IMP)findHighlightColor, "@@:");
    add(meta("NSColor"), "systemBlueColor", (IMP)systemBlue, "@@:");
    add(meta("NSColor"), "systemRedColor", (IMP)systemRed, "@@:");
    add(meta("NSColor"), "systemGreenColor", (IMP)systemGreen, "@@:");
    add(meta("NSColor"), "systemOrangeColor", (IMP)systemOrange, "@@:");
    add(meta("NSColor"), "systemYellowColor", (IMP)systemYellow, "@@:");
    add(meta("NSColor"), "systemPurpleColor", (IMP)systemPurple, "@@:");
    add(meta("NSColor"), "systemPinkColor", (IMP)systemPink, "@@:");
    add(meta("NSColor"), "systemBrownColor", (IMP)systemBrown, "@@:");
    add(meta("NSColor"), "systemGrayColor", (IMP)systemGray, "@@:");
    add(meta("NSColor"), "secondaryLabelColor", (IMP)secondaryLabel, "@@:");
    add(meta("NSColor"), "tertiaryLabelColor", (IMP)tertiaryLabel, "@@:");
    add(meta("NSColor"), "quaternaryLabelColor", (IMP)quaternaryLabel, "@@:");
    add(meta("NSColor"), "placeholderTextColor", (IMP)placeholderText, "@@:");
    add(meta("NSColor"), "_linenPatternImage", (IMP)returnNil, "@@:");

    // NSURL / cookies / attributed-string HTML export
    add(meta("NSURL"), "URLByResolvingAliasFileAtURL:options:error:", (IMP)urlByResolvingAliasFile, "@@:@Q^@");
    add(cls("NSHTTPCookieStorage"), "_getCookiesForDomain:", (IMP)cookiesForDomain, "@@:@");
    add(cls("NSHTTPCookieStorage"), "removeCookiesSinceDate:", (IMP)removeCookiesSinceDate, "v@:@");
    add(cls("NSHTTPCookieStorage"), "_initWithCFHTTPCookieStorage:", (IMP)initWithCFCookieStorage, "@@:^v");
    add(cls("NSAttributedString"), "_htmlDocumentFragmentString:documentAttributes:subresources:", (IMP)returnNil, "@@:{_NSRange=QQ}@^@");

    // Power assertions (App Nap does not exist on 10.6)
    add(cls("NSProcessInfo"), "beginActivityWithOptions:reason:", (IMP)returnNil, "@@:Q@");
    add(cls("NSProcessInfo"), "endActivity:", (IMP)doNothing, "v@:@");

    // Core Animation properties 10.6 lacks
    add(cls("CALayer"), "setShadowPath:", (IMP)doNothing, "v@:^v");
    add(cls("CALayer"), "setContentsFormat:", (IMP)doNothing, "v@:@");

    // Spelling / autocorrection UI (10.7)
    add(cls("NSSpellChecker"), "deletesAutospaceBeforeString:language:", (IMP)returnNO, "c@:@@");
    add(cls("NSSpellChecker"), "showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:", (IMP)doNothing, "v@:q@@{CGRect={CGPoint=dd}{CGSize=dd}}@@?");
    add(cls("NSSpellChecker"), "dismissCorrectionIndicatorForView:", (IMP)doNothing, "v@:@");
    add(cls("NSSpellChecker"), "recordResponse:toCorrection:forWord:language:inSpellDocumentWithTag:", (IMP)doNothing, "v@:q@@@q");

    // Events, scrolling, windows, gestures, accessibility
    add(meta("NSMenu"), "menuTypeForEvent:", (IMP)returnZero, "q@:@");
    add(cls("NSScrollView"), "setHorizontalScrollElasticity:", (IMP)doNothing, "v@:q");
    add(cls("NSScrollView"), "setVerticalScrollElasticity:", (IMP)doNothing, "v@:q");
    add(cls("NSWindow"), "beginSheet:completionHandler:", (IMP)beginSheetCompletion, "v@:@@?");
    add(cls("NSWindow"), "performWindowDragWithEvent:", (IMP)doNothing, "v@:@");
    add(cls("NSView"), "gestureRecognizers", (IMP)returnNil, "@@:");
    add(cls("NSView"), "addGestureRecognizer:", (IMP)doNothing, "v@:@");
    add(cls("NSView"), "removeGestureRecognizer:", (IMP)doNothing, "v@:@");
    add(cls("NSWorkspace"), "accessibilityDisplayShouldReduceMotion", (IMP)returnNO, "c@:");
    add(cls("NSWorkspace"), "accessibilityDisplayShouldInvertColors", (IMP)returnNO, "c@:");

    // The sheet delegate is the class object itself, so the callback is a class method.
    Class delegateClass = cls("_LeopardSheetCompletionDelegate");
    if (!delegateClass && cls("NSObject")) {
        delegateClass = objc_allocateClassPair(cls("NSObject"), "_LeopardSheetCompletionDelegate", 0);
        if (delegateClass)
            objc_registerClassPair(delegateClass);
        else
            delegateClass = cls("_LeopardSheetCompletionDelegate");
    }
    if (delegateClass)
        add(object_getClass((id)delegateClass), "sheetDidEnd:returnCode:contextInfo:", (IMP)sheetDidEnd, "v@:@q^v");
}
