FINAL REPORT

## Task: importmap — port upstream WebKit 6c1996aea8 "Implement importmaps" into 610

Branch `ffmpeg/importmap`, 10 commits `13637d7d29..e4dc8dd258` (HEAD e4dc8dd258), worktree clean, all staged by explicit path. Everything is on the SL-cross-compiled browser gate + both host JSC gates.

### What was ported / adapted / skipped

**(a) JSC — `Source/JavaScriptCore/`**
- `runtime/ImportMap.{h,cpp}` NEW (from upstream, adapted to 610's `URL`/`StringView`/JSON APIs): `URL resolve(const String& specifier, const URL& baseURL) const` (null URL = unmapped, so the existing 610 `TypeError: Module specifier does not start with "/", "./", or "../".` is preserved), `Expected<void, String> registerImportMap(const SourceCode&, const URL& baseURL, ImportMap::Reporter*)` (JSON parse → sort keys → imports + scopes with longest-prefix `"x/"` matching; parse errors go to the Reporter = console, map ignored), plus `resolveImportMatch`. Added to `Sources.txt` and `CMakeLists.txt` (header list, so WebCore can `#include <JavaScriptCore/ImportMap.h>`).
- `runtime/JSGlobalObject.{h,cpp}`: `importMap()` (out-of-line — inline needs the complete type), `isAcquiringImportMaps()/setAcquiringImportMaps()`, `setPendingImportMaps()/clearPendingImportMaps()`, `importMapStatusPromise()` via a `LazyProperty` (`m_importMapStatusPromise`, visited + initialized at LTC); `bytecode/LinkTimeConstant.h` + `builtins/BuiltinNames.h` for the new loader hooks.
- `builtins/ModuleLoader.js` (ES2017 only): `resolve` goes through the import map; `requestImportModule`/`resolve`/`fetch` first `await`s the import-map status promise when a map is pending, so module resolution **waits** for a pending inline import map, then re-resolves. `runtime/JSModuleLoader.{h,cpp}` wired the new hooks.
- `runtime/Completion.{h,cpp}`: `loadModule` now takes `const Identifier& moduleKey` (resolved key) and new `importModule(global, Identifier moduleName, referrer, params, fetcher)`; adapted callers `API/JSAPIGlobalObject.mm`, `jsc.cpp`; `runtime/JSGlobalObjectFunctions.{h,cpp}` for the reporter hook; `LazyProperty.h` small helper.

**(b) WTF `JSONValues`** — not needed: 610's JSONValue/ObjectBase API already covered everything ImportMap uses (verified by reading `JSONValue.h`); no WTF changes.

**(c) WebCore**
- `dom/ScriptElement.{h,cpp}`, `dom/LoadableImportMap.{h,cpp}` (new, inline import maps only): `ScriptType::ImportMap`, `"importmap"` type recognition, acquisition window (`isAcquiring/setAcquiringImportMaps` via ScriptController), registration on the page's `JSGlobalObject` **before** module scripts resolve, pending status cleared by scope-exit even on parse failure.
- `bindings/js/ScriptController.{h,cpp}`: `registerImportMap`, `setPendingImportMaps`, `isAcquiringImportMaps`; `loadModuleScriptInWorld`/`loadModuleScript` take `const URL&` (was `String`).
- `bindings/js/ScriptModuleLoader.cpp`: `resolveModuleSpecifier(document, importMap, specifier, baseURL)` — bare names go through `importMap().resolve(...)`, mapped to an absolute URL, otherwise falls back to the 610 path (TypeError for still-bare specifiers); `requestImportModule` re-resolves after the pending-map wait.
- `bindings/js/JSExecState.h`: `#include <wtf/URL.h>`; `loadModule(global, const URL& topLevelModuleURL, ...)` builds the `Identifier` to match the new `Completion::loadModule`.
- `dom/LoadableModuleScript.cpp`: passes `rootURL` instead of `rootURL.string()`.

**Skipped (allowed by task):** external `src=` import maps (removed upstream later anyway), multiple import maps per document (one per document), `integrity` section, worker import maps (610 has no `WorkerOrWorkletScriptController.cpp`; worker module loading is out of scope).

### Gate output
- `run-webcore-gate.sh . --suite js` — build OK (no ` error:` lines), deployed, **4/4 PASS**:
  `50-class-features`, `60-importmap-basic`, `61-importmap-scopes`, `62-importmap-github-shape` (the last is exactly GitHub's shape: absolute-URL map + external `crossorigin` module script importing `"react"`, `"react-dom/client"`, `"react/compiler-runtime"`).
  `nm -u WebCore.framework/WebCore | c++filt | grep -E 'JSC::|WebCore::'` → empty (no declared-but-undefined symbols).
- `run-jsc-tests.sh .` → **7/7 arm64-interp, 7/7 x86_64-jit**.
- `run-jsc-tests.sh . --upstream jsc-class --mode arm64-interp` → **60/60**.
- Sweep of added lines: no `std::optional`/`value_or`/`std::variant`/`if constexpr`/debug prints/TODOs.

### MANUAL items
None — all changes are inside the writable area.

### Needs supervisor verification on the real 10.6 machine
1. Merge `ffmpeg/importmap` and run the full `./build_610.sh` (the gate built only `ENABLE_WEBKIT=OFF` frameworks from my worktree; the full browser app with WebKit2 should behave identically but is unverified by me).
2. Load github.com in the browser and confirm the React UI starts (no `Module specifier does not start with "/"...` in the console). The gate pages prove the mechanism; real GitHub also depends on CSP/`crossorigin` fetch behaviour that only the live site exercises.
3. Keep an eye on `WebKit.app/Contents/Frameworks/10.6/JavaScriptCore` load on 10.6: the new `LazyProperty` for the status promise is visited in `JSGlobalObject::visitChildren`, and the framework links with `-undefined dynamic_lookup` — the `nm -u` check was clean, but a "Symbol not found" at launch would point at `ImportMap.cpp`/`JSGlobalObject.cpp` object inclusion in the unified build.
