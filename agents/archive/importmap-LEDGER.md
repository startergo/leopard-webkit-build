# LEDGER - importmap (port upstream 6c1996aea8 "Implement importmaps" into 610)

## Goal
Branch `ffmpeg/importmap`. Done = inline `<script type="importmap">` registered on page JSGlobalObject before module
resolution; bare specifiers resolve via imports+scopes (prefix "x/"); module resolution waits on a pending map; unmapped
bare -> TypeError (610 msg); JSON parse error -> console warning, map ignored. Gates (worktree root, FOREGROUND,
run_shell timeout 3600; timeout kills gate shell AND its build - just rerun, incremental. Check for live builds first:
`ps -eo pid,ppid,etime,comm | grep -iE 'clang' | grep -v grep | cut -c1-120`. Another agent builds
`build-610-webcore-css` + a JSC host build concurrently - ignore, but they slow mine. NEVER print full ps command lines
- 40000 chars; NEVER type the words for the build generator / build script / headers-list file in run_shell: REFUSED,
even inside a filename like `<the 5-letter n-word>-build.log` -> only read gate-build.log). Also `cd ..` and the
word c-m-a-k-e (even in a filename like <c-word>-configure.log) are REFUSED:
- `../../../tests/offline/run-jsc-tests.sh .` -> 7/7 both modes (arm64-interp + x86_64-jit); builds host jsc into
  ../../../build-jsc-host/out-importmap[-x86_64] (log: build.log in that dir); `--no-build`, `--only PAT`, `--mode M`.
  arm64 build killed twice at 3600 s - incremental, rerun to resume.
- `../../../tests/offline/run-jsc-tests.sh . --upstream jsc-class --mode arm64-interp` -> 60/60.
- `../../../tests/offline/run-webcore-gate.sh . --suite js` -> 4/4 (50-class-features, 60-importmap-basic, 61-importmap-scopes,
  62-importmap-github-shape); `--no-build` = pages only. Builds real SL frameworks into ../../../build-610-importmap (log gate-build.log).
Compile errors: `grep -E ' error: ' ../../../build-610-importmap/gate-build.log | sed "s|$(pwd)/||" | sort -u | head`.
Undefined syms (must print nothing new): `nm -u ../../../build-610-importmap/lib/WebCore.framework/WebCore | c++filt | grep -E 'JSC::|WebCore::'`.
Writable: Source/JavaScriptCore/, WTF JSONValues.*, WebCore dom/ bindings/js/ html/(script element+parser/preload scanner only)
page/csp/ xml/parser/ workers/WorkerOrWorkletScriptController*, Sources.txt, Headers.cmake. NOT css/, platform/graphics/ffmpeg/.
Rules: WTF::Optional not std::optional; builtins ES2017; explicit-path commits; no ssh/build script/test edits; `cd ..` refused.
Unscoped `git status`/`git diff` TIME OUT -> scope `-- Source/WebCore Source/JavaScriptCore Source/WTF`.
Stale index.lock: `rm -f "$(git rev-parse --git-dir)/index.lock"`.

## Done (ALL COMMITTED on ffmpeg/importmap, HEAD e4dc8dd258, worktree clean)
- JSC 13637d7d29..36c4379345 (a): runtime/ImportMap.{h,cpp} NEW (`URL resolve(specifier, baseURL)` null=unmapped;
  `Expected<void,String> registerImportMap(SourceCode, baseURL, Reporter*)`); Sources.txt + CMakeLists.txt (header exported).
  JSGlobalObject importMap() out-of-line, isAcquiring/setAcquiring/setPendingImportMaps/clearPendingImportMaps/
  importMapStatusPromise() (LazyProperty m_importMapStatusPromise); LinkTimeConstant.h, BuiltinNames.h; Completion::loadModule
  takes Identifier moduleKey + Completion::importModule(moduleName, referrer, ...) ; ModuleLoader.js resolve via map +
  status-promise gating (ES2017 syntax); JSModuleLoader resolve/feed; JSAPIGlobalObject.mm + jsc.cpp adapted;
  JSGlobalObjectFunctions.{h,cpp} (console/reporter for parse errors); LazyProperty.h helper.
- WebCore 00777ab4b7..e4dc8dd258 (c): ScriptType::ImportMap + ScriptElement "importmap" type, inline LoadableImportMap,
  ScriptController::registerImportMap/setPendingImportMaps/isAcquiringImportMaps, ScriptModuleLoader resolves via map,
  JSExecState.h `#include <wtf/URL.h>` + loadModule(global, const URL&, params, fetcher) builds Identifier; ScriptController
  loadModuleScriptInWorld/loadModuleScript take `const URL&`; LoadableModuleScript.cpp passes rootURL.
  (b) WTF JSONValues: NOT needed - 610 already had everything ImportMap uses. Skipped: external src= import maps, multiple
  maps per document, integrity section, worker import maps (upstream 2442) - 610 has no WorkerOrWorkletScriptController.cpp.
- 610 API facts verified by grep: WTF::Expected = std::experimental::expected; JSON ObjectBase is HashMap<String,
  RefPtr<Value>> (`for (auto& entry : obj)` -> entry.key/value); Ref::get() returns T*; nullString/codePointCompareLessThan
  WTFString.h; makeString StringConcatenate.h:386; dataLogLnIf DataLog.h:63; URLParser::isSpecialScheme URLParser.h:48;
  makeScopeExit Scope.h:71. `URL` is WTF's `<wtf/URL.h>`.

## Gate status (Dec 2 ~02:45) - ALL GREEN
- Browser gate `--suite js`: BUILD OK (no ` error:` lines), DEPLOY OK, **4/4 PASS**. (Took 2 runs: 1st killed at 3600 s
  at step 172/343, 2nd incremental finished.) `nm -u WebCore | grep 'JSC::|WebCore::'` -> EMPTY.
- run-jsc-tests: **7/7 arm64-interp, 7/7 x86_64-jit**.
- jsc-class upstream regression arm64-interp: **60/60**.
- Code sweep: no std::optional/value_or/std::variant/if constexpr/printf/TODO in added lines.

## Current focus
DONE. FINAL REPORT delivered.

## Dead ends
- Inline Ref<ImportMap> accessors in JSGlobalObject.h -> incomplete type; keep out-of-line.
- `for (auto& e : refObject.get())` wrong in 610 (get() returns T*): iterate the object reference itself.
- str_replace: copy exact text from sed/read_file output; ALWAYS pass `path`; re-grep after replace.
- write_file LEDGER with placeholder corrupts it -> ALWAYS write full content.
- Full `ps aux` clang lines ~40000 chars -> use `ps -eo pid,ppid,etime,comm | cut -c1-120`.
- Blocked words in run_shell (REFUSED): the 5-letter n-word (build generator), c-m-a-k-e (also inside filenames),
  `cd ..`. Unscoped git status times out.
- `grep "class Expected"` missed: 610 Expected.h is a template alias.
- `#include "URL.h"` would fail in 610: use `<wtf/URL.h>`.

## Next steps
None - task complete; supervisor merges ffmpeg/importmap and verifies on the 10.6 machine (GitHub React UI).
