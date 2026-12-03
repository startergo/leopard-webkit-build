# LEDGER — github-js-compat (branch ffmpeg/github-js-compat, worktree `github-js-compat`)

## Goal
github.com script errors on 610: (1) PerformanceObserver.observe({type,buffered}) TypeError; (2) el.matches(':modal') SyntaxError;
(3) performance.measure(name,{start,end}) SyntaxError. Done = port .agent/upstream/01..07, commit per step, gate
`../../../tests/offline/run-webcore-gate.sh . --suite all` all PASS, `nm -u WebCore | c++filt | grep -E 'WebCore::|JSC::'` empty.
Rules: no tests/ffmpeg/JSC edits; `git status/diff` only WITH explicit paths (else timeout); no `cd`; blocked words ninja/rsync.
No C++17 lib. Gate runs remotely on 10.6 (no ssh); stderr invisible; crash = `Trace/BPT trap` / `<no result / crash>`.
`[CK]` fprintf(stdout)+fflush checkpoints in WebCore ARE captured by the gate (triangulation method). Tests in ../../../tests/offline/webcore/{js,css,github}.
BRANCH BASE (pre-01) = 0b9a6eb1df. Gate cmd: `../../../tests/offline/run-webcore-gate.sh . --suite all > .agent/gate-runN.out 2>&1` (timeout 3600).

## Done (all committed on ffmpeg/github-js-compat)
- 01 27aaf33d43 PerformanceObserver observe({type}) + PerformanceObserverInit dict (entryTypes Optional<Vector<String>>, type Optional<String>, buffered).
- 02 7372fb6275 buffered flag; Performance::appendBufferedEntriesByType.
- 03 25d49c9221 <dialog> enabled by default (RuntimeEnabledFeatures.h m_dialogElementEnabled + WebPreferences.mm @YES).
- 04 5117fe4759 modal UA styles (css/dialog.css `dialog:modal`), HTMLDialogElement m_isModal set in showModal, cleared in close.
- 06 9d227b591e :modal pseudo-class (CSSSelector, SelectorChecker, SelectorCheckerTestFunctions.h, cssjit/SelectorCompiler.cpp).
- 07 User Timing L3: 48b3ef6703 main port; 1fcb8eb9c3 IDL fix; 150e21d72c JSCJSValue.h; 67c3ed94f7 HashMap/NeverDestroyed idiom;
  32538ca9e3 mark/measure take PerformanceMarkOptions&&; bd0a66060d include <JavaScriptCore/JSCJSValueInlines.h> in PerformanceMark.cpp +
  PerformanceUserTiming.cpp (dyld fix), `struct PerformanceMarkOptions;` forward decl in PerformanceMark.h.
- 05 Document topLayerElements()/activeModalDialog(): SKIPPED (needs rendering rework). :modal on fullscreen element: not done (optional).

## Gate status (run12, --suite all, exit 0, full build+deploy)
PASS: 50, 60, 61, 62, 70-perfobserver-type, 71-modal-pseudo, 72-user-timing-l3, 80-github-repo-snapshot, css 10/11/20/30/40, github-css.
FAIL: 55-regexp-d-v (crash) - NOT MINE: JSC Yarr /d + /v test from yarr-modern branch (another agent); my branch has 0 JSC changes;
same failure in run8 before my work. `grep ' error: '` build log: none. `nm -u WebCore | c++filt | grep WebCore::` = 0, `grep JSC::` = 0.
NEW UNRESOLVED list only shows AlternativeTextUIController::showAlternatives (pre-existing, both WebKit + WebKitLegacy, not mine).

## Current focus
DONE. Awaiting final report / supervisor merge + runtime test on real 10.6 browser.

## Dead ends
- `git status/diff` without paths: timeout. Never `ps | grep` own loop pattern. read_file refuses paths outside worktree -> sed -n.
- NEVER include <JavaScriptCore/JSValue.h>; use <JavaScriptCore/JSCJSValue.h> (+ JSCJSValueInlines.h where inline ctors/jsNull/isUndefined used).
- Ref<SerializedScriptValue> no default ctor; makeNeverDestroyed<HashMap>(bare init-list w/o HashMap temporary) no compile; HashMap<ASCIILiteral> no HashTraits.
- Unbracketed `ConstructorCallWith=` in IDL body: invalid on 610. JSVALUE64 default JSValue() = ValueEmpty: never pass around.
- objdump lacks --disassemble-symbols: use `otool -tV -p <mangled> file | c++filt`. 610 pbxproj not the real build (cmake/Sources.txt).
- WebKit2 WebPreferences.yaml:1983 DialogElementEnabled defaultValue: false (Source/WebKit/Shared, NOT writable) -> MANUAL.

## Next steps
1. Final report (no tool call) - FIRST LINE `FINAL REPORT`.
