# Task: github-js-compat - fix the two script errors github.com still raises on 610

## Why
After class features + CSS + import maps, github.com's React code runs on 610, but two errors remain (found by
instrumenting github.com/WebKit/WebKit on the 10.6 machine):
  1) `PerformanceObserver.prototype.observe({type:..., buffered:true})` -> "TypeError: Member PerformanceObserverInit.entryTypes
     is required" (called from GitHub's core-*.js). 610 only supports observe({entryTypes:[...]}).
  2) `element.matches(':modal')` -> "SyntaxError: The string did not match the expected pattern." (thrown while a GitHub
     chunk module evaluates, so that whole module fails). 610 does not know the :modal pseudo-class, and its <dialog> element
     is disabled by default (HTMLDialogElement is undefined in pages).
  3) `performance.measure("react-root:parse-data(code-view)", {start, end})` -> "SyntaxError: The string did not match the
     expected pattern." thrown from GitHub's react-core ReactBaseElement — 610 only has User Timing L2 (mark/measure take
     strings, return undefined). This is very likely what keeps the code-view loading skeletons on screen.

## Upstream (downloaded to .agent/upstream/, LayoutTests/ChangeLog stripped; apply in order, adapt by reading)
  01-perfobserver-type            d37ab8ceef  PerformanceObserver should work with 'type' and not just `entryTypes` (2020-07-28)
  02-perfobserver-buffered        0d9c2bcb5e  Implement PerfomanceObserverInit.buffered (2020-08-07)
  03-enable-dialog                85fcb7b313  Enable <dialog> element by default (2021-10-14)
  04-dialog-modal-ua-styles       a8c4c541c2  Add modal dialog UA styles (2021-06-30)
  05-document-toplayer-activemodal 7737d5c674 Add topLayerElements() and activeModalDialog() to Document (2021-07-09)
  06-modal-pseudo-class           55a211a3c5  Implement CSS :modal pseudo class (2022-05-09)
  07-user-timing-level3           bf586a39c3  Update User Timing interfaces to User Timing Level 3 (2020-09-22; ~1100 lines,
                                              new PerformanceMarkOptions/PerformanceMeasureOptions IDL dictionaries;
                                              written 3 months after our snapshot -> should apply with modest adaptation)
01/02 were written weeks after our 610 snapshot (2020-06-08) and should apply nearly cleanly. 03-06 need adapting: for 03 the
runtime flag default lives in Source/WebCore/page/RuntimeEnabledFeatures.h (m_dialogElementEnabled) AND
Source/WebKitLegacy/mac/WebView/WebPreferences.mm (`@NO, WebKitDialogElementEnabledPreferenceKey` -> @YES); 610's
HTMLDialogElement already has showModal()/close(). Port only what :modal needs (a reliable "is modal" state on the dialog,
cleared on close()/removal) - you do NOT need the full upstream top-layer rendering rework; if a hunk needs large unported
infrastructure, adapt minimally and say so. Also make `:modal` match the fullscreen element only if trivial (optional).
Commit after each upstream commit (or logical step):
    git add <explicit paths> && git commit -m "github-js-compat: NN <title> (<sha>)"

## 10.6 / 610 constraints
No std::optional / value_or / std::variant / C++17 library features (10.6 libc++ build): use WTF::Optional / valueOr / WTF::Variant.
New IDL files must be registered in Source/WebCore/CMakeLists.txt (+ DerivedSources.make); new .cpp in Sources.txt.

## Writable area
Source/WebCore/page/ (Performance*, PerformanceMark*, PerformanceMeasure*, PerformanceUserTiming*, RuntimeEnabledFeatures.*), Source/WebCore/css/ (SelectorChecker*, CSSSelector*, parser/
CSSSelectorParser*, html.css / dialog UA styles), Source/WebCore/cssjit/, Source/WebCore/html/HTMLDialogElement.*,
Source/WebCore/dom/ (Document top layer / modal dialog bits only), Source/WebCore/CMakeLists.txt, DerivedSources.make,
Sources.txt, Source/WebKitLegacy/mac/WebView/WebPreferences.mm (dialog default only).
NEVER touch Source/WebCore/platform/graphics/ffmpeg/ (YouTube playback) or Source/JavaScriptCore/. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only, run_shell timeout 3600; if a build is cut off by the
## timeout just re-run the same command - it continues incrementally)
    ../../../tests/offline/run-webcore-gate.sh . --suite all            # build + deploy + js AND css pages
    ../../../tests/offline/run-webcore-gate.sh . --suite all --no-build # pages only
Pages (../../../tests/offline/webcore/js and css): must stay PASS: 50-class-features, 60/61/62 import maps, css 10/11/20/30/40,
github-css. New targets: 72-user-timing-l3 (mark/measure options + return values), 70-perfobserver-type (type/buffered/entryTypes/supportedEntryTypes), 71-modal-pseudo (:modal in
matches/querySelector/stylesheet, dialog showModal/close/show), 80-github-repo-snapshot (real github.com repo page HTML,
JS loads live: PASS = no script errors and >= 3 React apps rendered, same as modern WebKit). All three PASS on modern WebKit
and FAIL on current 610. Compile errors: `grep -E ' error: ' ../../../build-610-github-js-compat/gate-build.log | head`.
Crash ("no result / crash"): you cannot ssh - write it in the ledger; the supervisor pulls the crash log. Before finishing:
`nm -u ../../../build-610-github-js-compat/lib/WebCore.framework/WebCore | c++filt | grep WebCore::` must print nothing.
Target: --suite all 14/14 (js 50,60,61,62,70,71,72,80 + css 10,11,20,30,40 + github-css). Do not edit tests.
Never run ./build_610.sh yourself; the gate runs it. The first build is a full WebKit build: start it early.

## Report
Per upstream commit: applied / adapted / skipped hunks and why; gate output; MANUAL items; anything GitHub still logs.
