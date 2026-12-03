# Task: web-compat-2 - constructable stylesheets + BroadcastChannel for WebKitLegacy 610

## Why
On the user's 10.6 Safari with 610, github.com shows the CSS text of its popover polyfill (`@layer popover-polyfill { :where([popover]) { position: fixed; ...`)
as visible page text. The polyfill does `new CSSStyleSheet().replaceSync(css)` + `root.adoptedStyleSheets = [...]`;
610 has no constructable stylesheets, so it falls back to injecting a <style> element. GitHub's "modern browser" check
(`"function"==typeof BroadcastChannel && "randomUUID" in crypto && ...`) also requires BroadcastChannel; failing that
check sends GitHub down legacy code paths. (randomUUID, replaceChildren, reportError, AbortSignal.abort/timeout,
requestSubmit are being done on another branch - do NOT implement those.)

## Upstream (in .agent/upstream/, LayoutTests/ChangeLog stripped; adapt by reading, apply in order)
  01-constructable-stylesheets  6f86bd6200  Add initial support for CSSStyleSheet constructor and TreeScope.adoptedStyleSheets (2022-09-26)
  02-adopted-observablearray    f51da7a90f  adoptedStyleSheets as ObservableArray (2022-10-01) - REFERENCE ONLY. Large bindings
                                            infrastructure; do NOT port it. Keep 01's FrozenArray-style attribute (assigning a new
                                            array works, which is what GitHub and the test do). Take only bug fixes from it if they apply.
  03-broadcastchannel           56f3b39fde  Add initial support for BroadcastChannel (2021-07-16). Port the WebCore part
                                            (dom/BroadcastChannel*, Page/PageConfiguration hook, EmptyClients, EventTargetFactory.in,
                                            build files) and the WebKitLegacy in-process registry
                                            (Source/WebKitLegacy/WebCoreSupport/WebBroadcastChannelRegistry.*, WebView.mm wiring).
                                            SKIP everything under Source/WebKit/ (WebKit2/NetworkProcess) and win/.
  04-broadcastchannel-enable    8252e061e2  Enable by default. In 610 the runtime flag lives in page/RuntimeEnabledFeatures.h and
                                            Source/WebKitLegacy/mac/WebView/WebPreferences.mm (+ WebView.mm preference plumbing); default ON.
Workers (BroadcastChannel in Worker scope) are optional; Window is required. 01 depends on Style::Scope changes; 610 predates
some of them (e.g. no "Style::Scope::didChangeActiveStyleSheetCandidates" variants) - adapt to 610's Style::Scope APIs.
Adopted sheets must apply in documents AND shadow roots, must update when a sheet is mutated (insertRule/replace/replaceSync),
and must not appear in document.styleSheets. Assigning a sheet that was not constructed -> NotAllowedError. replace() returns a
Promise resolved with the sheet; @import rules are ignored in constructed sheets (per 01).
Commit after each upstream commit (or logical step): git add <explicit paths> && git commit -m "web-compat-2: NN <title> (<sha>)"

## 10.6 / 610 constraints
No std::optional / value_or / std::variant / C++17 library features: use WTF::Optional / valueOr / WTF::Variant.
New IDL files: register in Source/WebCore/CMakeLists.txt (+ DerivedSources.make); new .cpp in Sources.txt (WebKitLegacy too).
Frameworks link with -undefined dynamic_lookup: anything declared but not defined/exported crashes at first call. The gate
prints "NEW UNRESOLVED C++ SYMBOLS"; that list must be empty.

## Writable area
Source/WebCore/css/ (CSSStyleSheet*, StyleSheetContents, MediaList, DocumentOrShadowRoot+CSSOM.idl, parser/CSSParserContext*, parser/CSSParserImpl*),
Source/WebCore/style/StyleScope.*, Source/WebCore/dom/ (TreeScope*, ShadowRoot*, Node.cpp, Document.* only where adopted sheets need it,
BroadcastChannel*, EventTargetFactory.in), Source/WebCore/bindings/scripts/ (only what 01 needs), Source/WebCore/page/ (Page*,
PageConfiguration*, RuntimeEnabledFeatures.*), Source/WebCore/loader/EmptyClients.*, Source/WebCore/CMakeLists.txt, Headers.cmake,
DerivedSources.make, Sources.txt, Source/WebKitLegacy/ (WebCoreSupport/WebBroadcastChannelRegistry.*, mac/WebView/WebView.mm,
mac/WebView/WebPreferences*.{h,mm}, CMakeLists.txt, Sources*.txt).
NEVER touch Source/WebCore/platform/graphics/ffmpeg/ (YouTube playback) or Source/JavaScriptCore/. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command,
## it continues incrementally)
    ../../../tests/offline/run-webcore-gate.sh . --suite all                      # build + deploy + js AND css pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 7 --no-build   # pages only (70-75)
New targets: 74-constructable-stylesheets, 75-broadcastchannel (both FAIL on current 610, PASS on modern engines).
Must stay PASS: js 50,55,60,61,62,70,71,72,80,91 and css 10/11/20/30/40 + github-css.
Expected FAIL on your branch (other branches own them, ignore): 73-github-apis, 90-adblock-network-cosmetic.
Compile errors: `grep -E ' error: ' ../../../build-610-web-compat-2/gate-build.log | head`. A crash ("no result / crash"): you
cannot ssh - write it in the ledger; the supervisor pulls the crash log. Do not edit tests. Never run ./build_610.sh yourself;
the gate runs it. The first build is a full WebKit build: start it early.

## Report
Per upstream commit: applied / adapted / skipped hunks and why; gate output; MANUAL items; known gaps.
