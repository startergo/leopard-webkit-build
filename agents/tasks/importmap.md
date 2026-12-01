# Task: importmap - port upstream WebKit's import maps (<script type="importmap">) into 610

## Why
github.com now ships `<script type="importmap">` mapping bare names ("react", "react-dom/client", "react-is",
"react/compiler-runtime", ...) to absolute https asset URLs, and its module scripts (`<script type="module"
crossorigin src=...>`) `import ... from "react"`. 610 has no import maps, so every such module fails with
`TypeError: Module specifier does not start with "/", "./", or "../".` and GitHub's React UI never starts.

## Upstream (downloaded to .agent/upstream/)
  01-implement-importmaps   6c1996aea8  "Implement importmaps" (Yusuke Suzuki, 2022-09-28, bug 220823)
LayoutTests/xcodeproj/ChangeLog hunks are already stripped (54 files, ~2500 lines). The commit is written against
WebKit ~2.3 years newer than 610 (snapshot 2020-06-08), so expect MANY rejects: port BY READING each hunk and adapting
to 610's module loader (Source/JavaScriptCore/builtins/ModuleLoader.js, runtime/JSModuleLoader.*, JSGlobalObject,
Completion.*) and WebCore script machinery (dom/ScriptElement*, LoadableClassicScript, LoadableModuleScript,
PendingScript, html/parser/HTMLScriptRunner + HTMLPreloadScanner, bindings/js/ScriptModuleLoader*, ScriptController).
Pieces:
  a) JSC: runtime/ImportMap.{h,cpp} (parse JSON, sort keys, resolve with imports + scopes, prefix "x/" matching),
     per-JSGlobalObject importMap(), import-map status promise integrated into the module loader pipeline so module
     resolution waits until a pending import map is loaded; bare specifiers resolve through the map, otherwise the
     existing TypeError stays.
  b) WTF: whatever JSONValues helpers ImportMap needs (only if 610 lacks them).
  c) WebCore: ScriptType::ImportMap, "importmap" type in ScriptElement, LoadableImportMap (inline import maps are
     what GitHub uses; external `src=` import maps were later REMOVED upstream - you may skip them), register the
     map with the page's JSGlobalObject before module scripts resolve, preload scanner must not choke on it.
Simplifications allowed: one import map per document (later upstream added multiple), no `integrity` section. Inline
import map JSON parse errors must be reported to the console and ignored (spec), not crash.
New source files go into Source/JavaScriptCore/Sources.txt / Source/WebCore/Sources.txt (+ Headers.cmake if a
header must be exported) - you MAY edit those lists for this task. Commit in logical steps, e.g.
    git add <explicit paths> && git commit -m "importmap: JSC ImportMap + module loader resolution (from 6c1996aea8)"

## 10.6 / 610 constraints
- C++: no std::optional / value_or / std::variant / C++17 library features in shipped code (10.6 libc++ build) -
  use WTF::Optional / valueOr / WTF::Variant. The host JSC gate compiles with a newer libc++ and will NOT catch this;
  the browser gate (run-webcore-gate) does.
- Builtins JS (ModuleLoader.js) is compiled into the binary by generator scripts - keep its syntax ES2017-compatible.

## Writable area
Source/JavaScriptCore/, Source/WTF/wtf/JSONValues.*, and in Source/WebCore/: dom/, bindings/js/, html/ (script
element + parser/preload scanner only), page/csp/, workers/WorkerOrWorkletScriptController*, xml/parser/,
Sources.txt, Headers.cmake. NEVER touch Source/WebCore/platform/graphics/ffmpeg/ (YouTube playback) or css/.
Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only, run_shell timeout up to 3600)
    ../../../tests/offline/run-webcore-gate.sh . --suite js            # build browser + deploy + js pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --no-build # re-run pages only
    ../../../tests/offline/run-jsc-tests.sh .                          # our JSC tests (00..60), both modes
    ../../../tests/offline/run-jsc-tests.sh . --upstream jsc-class --mode arm64-interp   # regression (60/60)
The browser gate builds the real Snow Leopard frameworks from YOUR worktree into ../../../build-610-importmap (the FIRST
build is a full WebKit build and takes a long time - start it early, let it finish; later builds are incremental),
serves ../../../tests/offline/webcore/js/ over HTTP on the 10.6 machine and runs each page in an offscreen WebView.
Pages: 50-class-features (must stay PASS), 60-importmap-basic (bare + "lib/" prefix + dynamic import + unmapped bare
still TypeError), 61-importmap-scopes, 62-importmap-github-shape (absolute-URL map + external crossorigin module
script importing "react", "react-dom/client", "react/compiler-runtime" - exactly GitHub's shape). 60-62 PASS on modern
WebKit and FAIL on stock 610 ("module never ran"). Compile errors: `grep -E ' error: ' ../../../build-610-importmap/gate-build.log | head`.
Crashes on the 10.6 machine: `ssh` is not allowed for you - report "no result / crash" in the ledger and the supervisor
will pull the crash log (watch for "Symbol not found" = a declared-but-undefined function: frameworks link with
-undefined dynamic_lookup, so `nm -u ../../../build-610-importmap/lib/WebCore.framework/WebCore | c++filt | grep -E 'JSC::|WebCore::'`
must print nothing new).
Target: js suite 4/4 PASS, run-jsc-tests 7/7 both modes, jsc-class 60/60 arm64-interp. Do not edit tests.
Never run ./build_610.sh yourself; the gate runs it.

## Report
What was ported / adapted / skipped per piece (a/b/c), files, gate output, MANUAL items.
