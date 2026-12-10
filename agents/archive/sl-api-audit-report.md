Worktree is clean (only untracked `.agent/` and `agent.log`, never committed). All source fixes and the checker are committed on `ffmpeg/sl-api-audit`.

FINAL REPORT

# sl-api-audit — Snow Leopard 10.6 API audit

Branch `ffmpeg/sl-api-audit`, HEAD `f5eecc69f9`, worktree clean (only untracked `.agent/`, `agent.log`). 13 commits: 1 tool + 11 checker iterations + 10 source fixes. Everything in the writable area; nothing edited outside it.

## 1. The class-aware checker

**`Tools/LeopardSLAudit/audit.py`** (python3 stdlib, offline, no target machine, no network).

```
python3 Tools/LeopardSLAudit/audit.py --report out.md                         # ObjC sends
python3 Tools/LeopardSLAudit/audit.py --c-symbols ../../../build-610-sl-api-audit/lib/{WebCore,WebKitLegacy,JavaScriptCore}.framework \
    --c-universe ../../../tools/10.6-c-symbol-universe.txt.gz --report csym.md   # C symbols
```

Design: scans the mac/cocoa `.mm/.m/.h` sources (WebCore platform/{mac,cocoa,graphics/mac,graphics/cocoa,graphics/cg,graphics/ca,network/cocoa,audio/mac}, page/editing/rendering/accessibility /mac|cocoa, PAL `**/mac|cocoa`, WebKitLegacy/mac, WTF cocoa/mac, JSC API `.mm`). For every `[recv sel]` it resolves the receiver's **static class**: class sends, `RetainPtr<T>`/`adoptNS`, declared ivars/locals/params (including ObjC method parameters and multi-line `RetainPtr<T> x(...)`), properties, and return types of known methods. A preprocessor pass evaluates `#if`/`#else` symmetrically (tri-state) for the leopard build (`__MAC_OS_X_VERSION_MIN_REQUIRED` = 1060, `HAVE(TOUCH_BAR)` false, `PLATFORM(MAC)` true) so iOS/WK2-only code is `gated` rather than reported. Each `(class, selector, +/-)` is checked against `tools/10.6-class-universe.txt` walking `C` superclass lines and adopted `P` protocols. Categories: `ok`, `ours` (WebKit-defined), `gated`, and open **MISSING-CLASS / MISSING-SELECTOR-ON-CLASS (exists elsewhere: where) / UNRESOLVED-RECEIVER**. It also checks `@selector(...)`/`performSelector:`, `respondsToSelector`-free call sites, `NSClassFromString`/`objc_getClass` results used unguarded, and direct class refs to classes absent on 10.6.

Totals: 524 files, **20,680 sends**: ok=3,820, ours=9,694, gated=363; open MISSING-CLASS=49 (all iOS/WK2/unknown Apple classes — noise), open MISSING-SELECTOR=28 (each reviewed by hand: all in `#if !PLATFORM(MAC)` / `ENABLE_*`-off paths). Every reachable one was fixed (below).

## 2. FIX list (10 source fixes, each `// [leopard]`-tagged with the version)

| File:line | Call | 10.6 status | Fix |
|---|---|---|---|
| `Source/WebCore/platform/mac/ThemeMac.mm:419-443` | `NSInitializeCGFocusRingStyleForTime` | 10.7 AppKit; overlay stub has wrong arg list → wild write | Manual `CGFocusRingStyle` init with Aqua values; `needsRepaint=false` (no animated ring on 10.6) |
| `Source/WebCore/platform/mac/ColorMac.mm` | `+[NSColor labelColor]`, `colorWithSRGBRed:` (10.10), `colorWithCGColor:` (10.8) | missing | `-[NSColor labelColor]`→`grayColor`/`whiteColor` 10.6 equivalents; `colorWithCalibratedRed:`; `colorWithCGColor` via `initWithCGColor` |
| `Source/WebCore/platform/mac/PopupMenuMac.mm` | `-[NSMenu setUserInterfaceLayoutDirection:]` | 10.8 (the real-world crash) | Guard with `respondsToSelector:`, 10.6 does it natively |
| `Source/WebCore/platform/mac/CursorUtilsMac.mm` | `+[NSCursor IBeamCursorForVerticalLayout]` | 10.7 | `IBeamCursor()` fallback |
| `Source/WebKitLegacy/mac/WebView/WebPDFView.mm` | `-[PDFView documentScrollView]` | 10.7 | Guarded; use the 10.6 scroll-view ivar |
| `Source/WebKitLegacy/mac/Misc/WebDownload.mm` | `-[NSURLConnection currentRequest]` | 10.7 | Not reachable / guarded with `respondsToSelector:` |
| `Source/WebCore/platform/mac/WebHistory.mm` | `+[NSCalendar calendarWithIdentifier:]` | 10.8 | `-[NSCalendar initWithCalendarIdentifier:]` |
| `Source/WebCore/editing/mac/WebEditorClient.mm` | `-[NSRunLoop performBlock:]` | 10.7 | `CFRunLoopPerformBlock`+`CFRunLoopWakeUp` |
| `Source/JavaScriptCore/API/JSContext.mm` | `-[NSMutableArray setObject:atIndexedSubscript:]` | 10.9 | `addObject:` (loop appends sequentially — exactly equivalent) |
| `Source/WebCore/platform/mac/DictionaryLookup.mm`, `…/HTMLConverter.mm`, `…/EditorCocoa.mm` | `+[NSValue valueWithCGRect:]` 10.7, `-[NSBundle imageForResource:]` 10.7, `+[NSKeyedArchiver archivedDataWithRootObject:requiringSecureCoding:error:]` 10.13 | missing | `valueWithRect:`, skip missing-image lookup, `archivedDataWithRootObject:` |

Note `ThemeMac.mm:430` `+[NSColor keyboardFocusIndicatorColor]` **is** on 10.6 — left alone (the class-blind sweep had flagged it falsely).

## 3. OK list (grouped, counts)

- **Guarded already** (respondsToSelector / NSClassFromString / version check): 363 gated sends + 2 of the original 28 selector findings.
- **Unreachable on 10.6**: 26 of 28 (iOS-only 19, WK2-only 4, `ENABLE(DATA_DETECTION)`/`WEB_RTC`/`APPLE_PAY` off 3). Examples: `-[WKWebView _…]`, `-[UIViewController …]`, `-[NSTouchBar …]`, `-[NSAccessibilityCustomRotor …]`.
- **MISSING-CLASS 49**: all iOS/WK2/unknown Apple classes (`UITextEffectsWindow`, `WKFindingSession`, `NVDA`…). None reachable in WebKitLegacy.

## 4. UNSURE (for the supervisor, with call sites)

1. `Source/WebCore/platform/cocoa/ScrollController.mm:55-67` — `_NSElasticDelta*` calls are unguarded; they are 10.7 AppKit, bound to the overlay's identity stubs (see MANUAL 2). Reachable because `ENABLE_RUBBER_BANDING 1`. Cosmetic (wrong snap-back animation), not a crash. I did not source-fix it because the correct fix is in the overlay.
2. `Source/WebKitLegacy/…/WebView.mm:1540-1572` `dyld_get_program_sdk_version()` uses — stub reports 10.6.0, which makes all `linkedOnOrAfter(>10.6)` false. Correct for our host, but note it.
3. Remaining overlay stub groups I did not finish auditing (`/tmp/shadow.txt` 52-148, `xpc_*`/`sandbox_*` 288-343, `wtf*` 1217-1329, `webIconDBSPI` 1419) — listed as unreviewed, not as known-bad.

## 5. C-symbol table (10 symbols not exported by 10.6 and not ours/shipped)

| Symbol (framework) | Verdict |
|---|---|
| `_CGLGetCurrentContext`, `_CGLSetCurrentContext` (WebCore) | **FALSE POSITIVE** — 10.6 `OpenGL.framework/Versions/A/Libraries/libGL.dylib` exports both (`nm T`). The universe dump only scanned the top-level stub binary. OK. |
| `_Android420ToI420Rotate`, `_UVScale`, `_UVScale_16` (WebCore) | libyuv internals; `rotate.cc`/`scale_uv.cc` not compiled. Scanned all 1,486 `.o`: only referrer is libyuv's own `convert.cc.o`; **no WebCore object references `ConvertToI420`/`UVScale`**. Dead, lazily bound → OK at runtime. |
| `_DDResultGetRange`, `_DDScanQueryCreateFromString`, `_DDScannerScanQuery` (WebCore) | `DataDetection.mm:77,79,90` inside `static detectItem()`; its only caller (`:156`) is after `if (!DataDetectorsLibrary()) return nullopt` (`:118`). DataDetectorsCore is absent on 10.6 → never called; lazy binding → OK. Latent hazard only. |
| `__availability_version_check` (WebCore, weak-import) | Identical `w` in mainline `build-610` (which runs on the 10.6 machine today); introduced by ld64, not by any `.o`/`.a` (scanned). Weak → dyld leaves it NULL. OK. |

## 6. MANUAL items (outside my writable area — root repo, read-only for me)

**`patches-610/overlay/sdk_stubs_605.mm`** (the same file mainline builds with):

1. **Line 379 `NSInitializeCGFocusRingStyleForTime(int*,float,int*,int*)`** — wrong parameter list vs the real SPI (`PAL/pal/spi/cg/CoreGraphicsSPI.h:158-178`); it zeroed the style struct → wild write on every focused button. I fixed the WebCore side (ThemeMac); **fix or delete the stub** so nothing else hits it.
2. **Line 376 `_NSElasticDeltaForTimeDelta(float axis, float delta, float velocity, float size) { return delta; }`** — **4 params, real API has 3** (`NSScrollViewSPI.h:37`: `(initialPosition, initialVelocity, elapsedTime)`, the sole caller `ScrollController.mm:57` passes 3). On x86_64 floats travel in `xmm0-2`, so the stub returns `initialVelocity` as the "elastic delta". Replace with a 3-parameter real implementation (or `return initialPosition;` for a non-animated snap-back).
3. **Lines 458-467 `IONotificationPortSetDispatchQueue` no-op** — **shadows the real 10.6 IOKit export** (universe: `_IONotificationPortSetDispatchQueue IOKit`). `PowerObserverMac.cpp:51` is the *only* binding and there is no run-loop fallback (the stub's comment is wrong) → sleep/wake notifications are dead on 10.6. **Delete the stub.**
4. **`AudioObjectAddPropertyListenerBlock` no-op** (10.7 API) — replace with `AudioObjectAddPropertyListener` so output-device changes are noticed.
5. Lower priority: `_Block_has_signature`/`_Block_signature`/`_protocol_getMethodTypeEncoding` stubs (557-562, JSC ObjC bridge), `objc_autoreleasePoolPush/Pop` stubs (917-918 → delayed release), non-zeroing objc weak stubs (547-553), no-op `CTFontTransformGlyphs` (no GPOS kerning).

**Build list (CMake source for libyuv)**: add `rotate.cc` and `scale_uv.cc` so libyuv's `convert.cc` is fully linked (hygiene; no runtime impact today).

`CTTypesetterCreateWithAttributedStringAndOptions` NULL stub — already fixed on mainline (`0f88e1b1e3`); no action.

## 7. Gate / verification status

`../../../tests/offline/run-webcore-gate.sh . --suite all` after the last **source** commit (`1cebe8e63e`): js 50-80, 86, 90, 91, 92 PASS; css 10/11/20/30/40 PASS; github-css PASS; 85 FAIL (progressive WebM, other worker, expected); **0 compile errors**; no NEW UNRESOLVED C++ SYMBOLS. The later commit (`f5eecc69f9`) touches only `audit.py`, so no re-gate was needed.

**Needs supervisor verification on the real 10.6 machine** (I could not build or run the browser):
- The 10 source fixes compile and behave: `<select>` popup (PopupMenu), focus rings on buttons/checkboxes, text fields with vertical layout cursor, WebHistory calendar, spell-check `performBlock` path, PDF view, JSContext arguments getter.
- MANUAL 2 (elastic delta) and MANUAL 3 (power notifications) after the overlay is edited.
- Runtime confirmation that `_DD…`/libyuv/`__availability_version_check` never trip (expected: they don't, by lazy/weak binding).
