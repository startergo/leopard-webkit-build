# Task: sl-api-audit - find and guard every call that does not exist on Snow Leopard 10.6

## Why
610 is compiled against the 10.6 SDK plus overlay headers that declare 10.7+ AppKit/Foundation/CG API, and the
frameworks link with -undefined dynamic_lookup. So the compiler and linker cannot catch a call that 10.6 cannot answer.
At runtime it is a crash: `doesNotRecognizeSelector:` -> NSInvalidArgumentException -> SIGABRT, or a missing C symbol
resolved to a stub. Recent real crashes on the 10.6 Mac Pro:
- `-[NSMenu setUserInterfaceLayoutDirection:]` (PopupMenuMac::show, every <select> click). The selector exists on
  10.6 but only on NSCell, so the old class-blind sweep (tools/selector-sweep.sh, strings universe) missed it.
- A WebKitLegacy `RELEASE_ASSERT_NOT_REACHED` reached on 10.6 (different class of bug, already fixed).
- Earlier: `+[NSColor labelColor]`, `+[NSCursor IBeamCursorForVerticalLayout]`, `-[PDFView documentScrollView]`,
  `-[NSURLConnection currentRequest]`; and a no-op C stub `CGPathAddUnevenCornersRoundedRect` that silently produced
  empty paths (blank GitHub file table).

## Inputs (read-only; in .agent/upstream/ and the root repo tools/)
- `tools/10.6-class-universe.txt` - CLASS-AWARE dump from a real 10.6.8 machine (tools/class-universe-dump.m):
  `C <class> <superclass>`, `- <class> <sel>` (instance methods the class itself implements), `+ <class> <sel>`
  (class methods), `P <class> <protocol>`. A send is valid if the receiver's class or any superclass (walk the C
  lines) implements the selector on the right side. 3474 classes, 74k lines.
- `tools/10.6-c-symbol-universe.txt.gz` - every exported C symbol (`_name lib`) of /usr/lib, /usr/lib/system and all
  /System/Library/Frameworks (+ sub-frameworks) on 10.6.8.
- `tools/10.6-runtime-universe.txt`, `tools/selector-sweep.sh`, `tools/SELECTOR-SWEEP.md`, `tools/selector-sweep-safe.txt`
  - the existing class-blind method and its safe list (read SELECTOR-SWEEP.md first; reuse what fits).
- The built frameworks: `../../../build-610-sl-api-audit/lib/{WebCore,WebKitLegacy,JavaScriptCore}.framework` after
  your first gate build (and `../../../build-610/lib` for the current mainline build).

## Work
1. Build a CLASS-AWARE checker (Python, in Tools/LeopardSLAudit/ in your worktree). For every ObjC message send in
   the ObjC/ObjC++ sources that are compiled for mac (Source/WebCore/platform/{mac,cocoa,graphics/mac,graphics/cocoa,
   graphics/cg,graphics/ca,network/cocoa,network/mac,audio/mac,...}, Source/WebCore/{page,editing,rendering,accessibility}
   /mac|cocoa, Source/WebCore/PAL/pal/**/mac|cocoa, Source/WebKitLegacy/mac/**, Source/WTF/wtf/{cocoa,mac},
   Source/JavaScriptCore/API/*.mm), resolve the receiver's static class where possible (class sends `[NSFoo bar]`,
   ivars/locals/params with declared types, properties, return types of known methods, RetainPtr<NSFoo>/adoptNS, `.get()`)
   and check the (class, selector, +/-) triple against the class universe including superclasses and adopted
   protocols. Report: MISSING-CLASS, MISSING-SELECTOR-ON-CLASS (exists elsewhere: name where), UNRESOLVED-RECEIVER.
   Also check `@selector(...)` used with performSelector / respondsToSelector-free call paths, NSClassFromString
   results used unguarded, and `[Foo class]` / `@available`-style references to classes missing on 10.6
   (`objc_getClass`, class refs: a missing class referenced directly crashes at load or send).
   Keep it reproducible: `python3 Tools/LeopardSLAudit/audit.py --report out.md` with no network and no target machine.
2. C symbols: list every undefined symbol of our three frameworks (`nm -u`, plus the ones bound via dynamic_lookup)
   that is NOT exported by the 10.6 C universe and NOT defined in our frameworks or libc++/ICU we ship. For each:
   is it stubbed (patches-610/overlay/leopard_compat.mm in the root repo, read-only for you) and is the stub
   semantically right or a silent no-op that changes behaviour (like the rounded-rect one)? Do not edit the overlay;
   list wrong stubs as MANUAL with the exact fix you propose.
3. Classify every finding: (a) reachable on 10.6 and missing -> FIX; (b) guarded already (respondsToSelector,
   version check, `#if` for 10.6) -> OK; (c) unreachable on 10.6 (iOS-only, WK2-only, feature disabled in our CMake) ->
   OK with reason; (d) unsure -> list for the supervisor with the call site.
4. FIX each (a) in source: guard with `respondsToSelector:` / `NSClassFromString` / `instancesRespondToSelector:`
   and give a 10.6-equivalent fallback (what 10.6 AppKit does natively), or skip the call when it is cosmetic. Mark
   every fix with a `// [leopard]` comment naming the 10.x version the API appeared in. One commit per area
   (e.g. "sl-api-audit: PopupMenu/ContextMenu", "sl-api-audit: NSColor"). Keep fixes minimal; no refactors.
5. Where a fix is in a path a page can trigger, add a gate page under tests/offline/webcore/js/ only if the path runs
   in the offscreen webprobe (no menus/drag/modal tracking); otherwise list the manual repro in the report.

## Writable area
Source/WebCore/** .mm/.m/.h files for mac/cocoa (not Source/WebCore/platform/graphics/ffmpeg/ - another worker owns
it), Source/WebCore/PAL/**, Source/WebKitLegacy/mac/**, Source/WTF/wtf/cocoa|mac, Source/JavaScriptCore/API/*.mm,
Tools/LeopardSLAudit/ (new). Root-repo files (patches-610/overlay, tools/, tests/) are READ-ONLY: write proposed
changes into the report as MANUAL. Do not change behaviour on the modern-SDK path where it is #if'd separately.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all          # build + deploy + all pages
Must stay PASS: everything that passes on mainline (js 50-80, 86, 90, 91, 92; css 10/11/20/30/40; github-css).
Expected FAIL: 85 (progressive WebM, other worker). No "NEW UNRESOLVED C++ SYMBOLS". Compile errors:
`grep -E ' error: ' ../../../build-610-sl-api-audit/gate-build.log | head`. Never run ./build_610.sh yourself.
Commit with explicit paths only (git add <paths>; never -A). No ssh: you cannot reach the 10.6 machine; the universe
files are the ground truth.

## Report
Checker design and how to run it; totals per category; the FIX list (file:line, call, 10.6 status, fix); the OK list
grouped by reason (counts + a few examples); the UNSURE list; the C-symbol table with stub verdicts and MANUAL items.
