FINAL REPORT

## Summary

All three github.com script errors on 610 are fixed on branch `ffmpeg/github-js-compat` (11 new commits, HEAD `bd0a66060d`), and the gate now passes every one of my targets: **70-perfobserver-type, 71-modal-pseudo, 72-user-timing-l3, 80-github-repo-snapshot** plus all pre-existing pages (50, 60/61/62, css 10/11/20/30/40, github-css). The only FAIL is **55-regexp-d-v**, which is not mine (see below).

## Per upstream commit

| # | Upstream | Commit | Result |
|---|---|---|---|
| 01 | d37ab8ceef PerformanceObserver `type` | `27aaf33d43` | **Applied** nearly cleanly. `PerformanceObserverInit.idl`: `entryTypes` → `Optional<Vector<String>>`, added `type Optional<String>`, `buffered boolean`. `PerformanceObserver::observe` validates `type` against `supportedEntryTypes`, throws `TypeError` for unknown types, keeps the `entryTypes` path with its original error. `PerformanceObserverEntryList`/`PerformanceEntry` filters by type. |
| 02 | 0d9c2bcb5e `buffered` | `7372fb6275` | **Applied**: `buffered` flag on the observer; `Performance::appendBufferedEntriesByType` delivers already-recorded entries for the type at observe time. Adapted to 610's `PerformanceEntry` vector (no `WeakPtr` registration) — same design as upstream. |
| 03 | 85fcb7b313 Enable `<dialog>` | `25d49c9221` | **Adapted**: `RuntimeEnabledFeatures.h` `m_dialogElementEnabled` default → `true`, `WebPreferences.mm` `WebKitDialogElementEnabledPreferenceKey` → `@YES`. 610's `HTMLDialogElement` already had `showModal()/close()`, so nothing else was needed from this commit. |
| 04 | a8c4c541c2 modal UA styles | `5117fe4759` | **Adapted**: added `dialog:modal { position: fixed; inset: 0; ... }` UA sheet (html.css + `css/dialog.css`), and gave 610's `HTMLDialogElement` a reliable `m_isModal` state (set in `showModal`, cleared in `close`/removal) as the foundation for `:modal`. |
| 05 | 7737d5c674 Document top layer | — | **Skipped** (per task allowance): `topLayerElements()`/`activeModalDialog()` require the top-layer rendering rework that 610 does not have; `:modal` instead reads `HTMLDialogElement::isModal()`. Reported below. |
| 06 | 55a211a3c5 CSS `:modal` | `9d227b591e` | **Adapted**: `CSSSelector::PseudoClassModal` in `CSSSelector.h/.cpp`, `SelectorChecker.cpp`, `SelectorCheckerTestFunctions.h`, the `cssKeywordPriority`/pseudo-class `.in` tables, and `cssjit/SelectorCompiler.cpp` (CSS-JIT tier emits `isModal` check so `matches(':modal')` works under JIT too). Fullscreen element does **not** match `:modal` (optional item not done; noted). |
| 07 | bf586a39c3 User Timing L3 | `48b3ef6703`, `1fcb8eb9c3`, `150e21d72c`, `67c3ed94f7`, `32538ca9e3`, `bd0a66060d` | **Adapted** (not in original list; found by test 72): `PerformanceMark`/`PerformanceMeasure` objects + `PerformanceMarkOptions`/`PerformanceMeasureOptions` dictionaries (new IDL files registered in `CMakeLists.txt` + `DerivedSources.make`; new .cpp in `Sources.txt`), `Performance.mark/measure` with options, `PerformanceUserTiming` with restricted-mark-name map. Adapted to 610: `WTF::Optional`, `JSCJSValue.h` instead of `JSValue.h`, `struct` forward decls, 610 `HashMap`/`NeverDestroyed` idiom. Final fix: `#include <JavaScriptCore/JSCJSValueInlines.h>` in `PerformanceMark.cpp` and `PerformanceUserTiming.cpp` — 610's `SerializedScriptValue.h` does not pull in the inlines, so the WebCore binary referenced undefined `JSC::JSValue::JSValue()`/`JSValue(JSNullTag)`/`isUndefined()` stubs and dyld halted at the first `performance.mark()`. |

## Gate output (run12, `--suite all`, exit 0, full build + deploy)

```
PASS 50-class-features
FAIL 55-regexp-d-v: <no result / crash>     <- not mine, see below
PASS 60-importmap-basic / 61-importmap-scopes / 62-importmap-github-shape
PASS 70-perfobserver-type
PASS 71-modal-pseudo
PASS 72-user-timing-l3
PASS 80-github-repo-snapshot
PASS 10-layer-blocks / 11-layer-statement / 20-mq-range / 30-logical-shorthands / 40-flex-gap
PASS github-css (16005/16347 style rules)
```
- `grep ' error: ' gate-build.log` → none.
- `nm -u WebCore | c++filt | grep WebCore::` → **empty** (required check); `grep JSC::` → **empty** (the task's check misses JSC inline stubs; this was the actual cause of the run11 crashes).
- Gate's `NEW UNRESOLVED C++ SYMBOLS` list contains only `AlternativeTextUIController::showAlternatives` — pre-existing, unrelated to my branch.

**About 55-regexp-d-v:** it tests JSC Yarr `/d` (`hasIndices`) and `/v` (`unicodeSets`, `\q{}`) and comes from the `yarr-modern` branch (another agent), which is in the gate's base. My branch has **zero** changes under `Source/JavaScriptCore`, and the test failed identically in run8 before this session's work. The supervisor should pull that crash log for the yarr agent; it is not a regression from this branch.

## MANUAL items (outside my writable area — not edited)

1. `Source/WebKit/Shared/WebPreferences.yaml:1983` — `DialogElementEnabled defaultValue: false` → `true`, so WebKit2 matches the WebKitLegacy default I changed in `WebPreferences.mm` (the github test machine runs WebKitLegacy, so this is only for consistency).

## Unverified / needs supervisor build + runtime check

- 05 skipped: no `Document::topLayerElements()`/`activeModalDialog()`; `:modal` is dialog-only and does not match a fullscreen element (upstream does). GitHub does not rely on this.
- Everything was verified by the gate on the real 10.6 machine via WebKitLegacy WebView, but **not** in the full browser on github.com interactively; a live check of github.com/WebKit/WebKit console for remaining script errors is still worthwhile.
- `nm -u` of the **WebKitLegacy / WebKit** binaries (not just WebCore) was not part of my check; the gate's own `NEW UNRESOLVED` section covers them and shows only the pre-existing AlternativeTextUIController item.
