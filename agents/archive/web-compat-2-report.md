FINAL REPORT

## Summary

Both targets for web-compat-2 now **PASS** on the 610 gate: `74-constructable-stylesheets` and `75-broadcastchannel`. Gate run 10 (commit `de60e2ce5e`): build OK, deploy OK, 0 compile errors, no "NEW UNRESOLVED C++ SYMBOLS", **18/21** — the 3 failures (73-github-apis, 90-adblock-network-cosmetic, 76-focus-visible) belong to other branches. All previously-passing pages still pass (js 50,55,60,61,62,70,71,72,80,91; css 10/11/20/30/40; github-css 16005/16337 rules).

12 commits on `ffmpeg/web-compat-2` (`fc2ef9b430`..`de60e2ce5e`), all staged by explicit path; `Source/` is clean (only untracked `.agent/` + `agent.log`, not committed).

## Per upstream commit

**01 — 6f86bd6200 Constructable stylesheets** — *applied, adapted to 610* (commits `fc2ef9b430 bf9a537db0 e72b867724 4b73f5a219 559492f770 27eeb3937c`)
- `css/CSSStyleSheet.{h,cpp,idl}`: `new CSSStyleSheet(options)` with `disconnected`, `baseURL`, `media` options; `replace()`/`replaceSync()`; `constructorDocument()` out-of-line (610 `WeakPtr::get` needs complete type); @import rules ignored in constructed sheets via `parser/CSSParserContext::shouldIgnoreImportRules` + `CSSParserImpl`. Adapted: interface-level `Constructor(optional CSSStyleSheetInit)` + `ConstructorCallWith=Document` + `ConstructorMayThrowException` (not the 610-less `[NewObject]` object-style), and a hand-written `css/CSSStyleSheetInit.{idl,h}` because 610 has no generated dictionary headers for this.
- `dom/TreeScope.{h,cpp}`, `dom/DocumentOrShadowRoot.idl`, `dom/ShadowRoot.cpp`, `style/StyleScope.{h,cpp}`: `adoptedStyleSheets` as a FrozenArray-style attribute; applies in **both** Document and ShadowRoot (`m_activeAdoptedStyleSheets` appended to the active sheet list, so mutations via insertRule/replace/replaceSync restyle naturally); **not** in `document.styleSheets`; non-constructed sheet or foreign `constructorDocument` → `NotAllowedError`; `~TreeScope` detaches adopting scopes. Adapted to 610's `Style::Scope` API (no `didChangeActiveStyleSheetCandidates` variants).
- Registered in `CMakeLists.txt`, `DerivedSources.make`, `Headers.cmake`; `RuntimeEnabledFeatures::constructableStylesheetsEnabled()` default ON.
- *Skipped*: the bindings-script generator changes from 01 (not needed with the hand-written init header); `EnabledAtRuntime` at interface level (see MANUAL).

**02 — f51da7a90f ObservableArray** — *reference only, not ported* (per task). Kept 01's FrozenArray attribute; no bug fixes from it were needed.

**03 — 56f3b39fde BroadcastChannel** — *WebCore + WebKitLegacy parts applied, adapted* (commits `802a864bff 9df26a3e07 27eeb3937c b5a52d5cfb 05307309d1 de60e2ce5e`)
- `dom/BroadcastChannel.{h,cpp,idl}`, `BroadcastChannelIdentifier.h`, `BroadcastChannelRegistry.h`, `PageConfiguration` (`Ref<BroadcastChannelRegistry>` as last ctor param), `Page.h`, `loader/EmptyClients.h` (`EmptyBroadcastChannelRegistry`), `EventTargetFactory.in`, `Sources.txt`.
- WebKitLegacy: `WebCoreSupport/WebBroadcastChannelRegistry.{h,cpp}` (in-process, main-thread map, per private session; no `config.h` include — that target has none on its path), `mac/WebView/WebView.mm` (PageConfiguration sites + `_preferencesChanged`), WebKitLegacy CMake/Sources.
- *Skipped*: everything under `Source/WebKit/` (WebKit2/NetworkProcess) and `win/`; Worker-scope support (task: optional) — the port is `Exposed=Window`, main-thread only, which let me drop upstream's `crossThreadCopy`/`ensureOnMainThread` machinery that 610 lacks.
- **Two 610-specific IDL fixes discovered by the gate**: (a) 610's CodeGeneratorJS silently ignores the `[CallWith=…] constructor(DOMString)` operation form → object was `NotConstructable`; moved to interface-level `Constructor(DOMString name)` + `ConstructorCallWith=ScriptExecutionContext`. (b) 610 `void` operations do not throw implicitly; `postMessage` needed `[MayThrowException]` (same as 610's own `MessagePort.idl`) or the `InvalidStateError` after `close()` was dropped.

**04 — 8252e061e2 Enable by default** — *applied* (part of `22c7952906`): runtime flag default ON in `page/RuntimeEnabledFeatures.h`; `WebPreferences.mm` static key `@"YES"` + accessors, declared in `WebPreferencesPrivate.h` (preference key is a static in `.mm` because `WebPreferenceKeysPrivate.h` is outside the writable area), plumbed in `WebView.mm`.

## MANUAL items (optional, outside writable area)
None required. *Optional*: to make the prefs actually hide `CSSStyleSheet`/`BroadcastChannel` when off, add `macro(BroadcastChannel)` and `macro(CSSStyleSheet)` to `Source/WebCore/bindings/js/WebCoreBuiltinNames.h` and restore `[EnabledAtRuntime=…]` at interface level in both IDLs. I deliberately left the constructors ungated (610's hand-listed BuiltinNames lacks these names). With the flags default ON this has no effect on the default configuration.

## Known gaps
- No BroadcastChannel in Workers (Window only; optional per task).
- `adoptedStyleSheets` is FrozenArray-style (assign a new array), not an ObservableArray (per task; in-place `push()` on the assigned array won't apply — same as upstream 01).
- 73, 76, 90 failing pages are not mine (other branches).

## Needs supervisor runtime verification on 10.6
The gate runs on the build host, not the 10.6 machine. Please check on the real browser: (1) github.com no longer shows the popover-polyfill CSS as page text (constructed-sheet path now taken); (2) github.com's "modern browser" check passes via `typeof BroadcastChannel === "function"` (combined with the other branch's `randomUUID` etc.); (3) no first-call crash from `WebBroadcastChannelRegistry` on 10.6 (WebKitLegacy is built with `-undefined dynamic_lookup`; the gate's unresolved-symbol list was empty, but only a real launch exercises it); (4) constructed sheets visually apply inside shadow roots on a real page.
