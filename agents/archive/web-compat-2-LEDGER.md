# LEDGER web-compat-2 (branch ffmpeg/web-compat-2, worktree = cwd; WebCore at Source/WebCore)

## Goal
Port constructable stylesheets (upstream 6f86bd6200, FrozenArray-style adoptedStyleSheets; NOT ObservableArray 02) and
BroadcastChannel (56f3b39fde WebCore + WebKitLegacy registry; 8252e061e2 default ON) to 610 so gate pages 74-constructable-
stylesheets and 75-broadcastchannel PASS. Must stay PASS: js 50,55,60,61,62,70,71,72,80,91; css 10/11/20/30/40 + github-css.
Expected FAIL (other branches): 73, 90 (and 76-focus-visible, not mine). Commit per step `web-compat-2: NN <title> (<sha>)`,
explicit paths. Edit only writable area; NEVER platform/graphics/ffmpeg or JSC. Finish -> reply starting `FINAL REPORT`.
Upstream diffs: .agent/upstream/0N-*.diff. Gate: `../../../tests/offline/run-webcore-gate.sh . --suite all > .agent/gate-runN.log 2>&1`
(timeout 3600; incremental). Errors: `grep -E ' error: ' ../../../build-610-web-compat-2/gate-build.log | sort | uniq -c`.
Ninja stops launching new jobs after 1st failure -> re-gate repeatedly. No compile_commands.json in build dir.
Generated bindings: ../../../build-610-web-compat-2/DerivedSources/WebCore/JS*.cpp (grep there to see what generator emitted).

## Done (ALL COMMITTED on branch; untracked .agent/ + agent.log only)
01 b4a029bac9 fc2ef9b430 bf9a537db0 4b73f5a219 e72b867724 559492f770: css/CSSStyleSheet.{h,cpp,idl} (interface-level
   `Constructor(optional CSSStyleSheetInit options)` + ConstructorCallWith=Document + ConstructorMayThrowException),
   css/CSSStyleSheetInit.{idl,h} (hand-written dict struct), parser/CSSParserContext (shouldIgnoreImportRules),
   dom/TreeScope.{h,cpp} (adoptedStyleSheets FrozenArray; NotAllowedError for non-constructed / foreign constructorDocument;
   ~TreeScope removes adopting scopes; TreeScope is NOT a Node -> rootNode()), dom/DocumentOrShadowRoot.idl,
   style/StyleScope.{h,cpp} (m_activeAdoptedStyleSheets for Document AND ShadowRoot, appended to activeCSSStyleSheets, not in
   document.styleSheets), dom/ShadowRoot.cpp, RuntimeEnabledFeatures constructableStylesheetsEnabled default ON.
   Registered in CMakeLists.txt + DerivedSources.make + Headers.cmake.  >>> GATE 74 PASSES (runs 8, 9).
03/04 802a864bff 9df26a3e07 22c7952906 b5a52d5cfb 05307309d1: dom/BroadcastChannel.{h,cpp,idl}, BroadcastChannelIdentifier.h,
   BroadcastChannelRegistry.h, PageConfiguration (Ref<BroadcastChannelRegistry> ctor param LAST), Page.h
   m_broadcastChannelRegistry, EmptyClients EmptyBroadcastChannelRegistry, runtime flag default ON + WebPreferences.mm
   static key @YES + accessors + WebPreferencesPrivate.h, EventTargetFactory.in, Sources.txt. WebKitLegacy
   WebCoreSupport/WebBroadcastChannelRegistry.{h,cpp} (main-thread map, per private session; no config.h include),
   WebView.mm (PageConfiguration sites + _preferencesChanged), WebKitLegacy CMake + Sources.
27eeb3937c: dropped interface-level EnabledAtRuntime from both idls (610 hand-listed WebCoreBuiltinNames.h lacks
   macro(CSSStyleSheet)/macro(BroadcastChannel)). Flags/prefs kept (default ON).
05307309d1: BroadcastChannel.idl interface-level `Constructor(DOMString name)` + `ConstructorCallWith=ScriptExecutionContext`
   (610 generator silently drops the `constructor()` operation form -> was NotConstructable).
UNCOMMITTED: nothing. de60e2ce5e: BroadcastChannel.idl postMessage -> `[CallWith=GlobalObject, MayThrowException] void postMessage(any message)`
   (610 precedent dom/MessagePort.idl:34). C++ already returns ExceptionOr w/ InvalidStateError when closed; IDL had dropped it.

## Gate status
RUN 10 (de60e2ce5e) FINAL: BUILD OK, deploy OK, 0 compile errors, no "NEW UNRESOLVED C++ SYMBOLS" line.
   18/21: PASS 50,55,60,61,62,70,71,72,74,75,80,91 + css 10/11/20/30/40 + github-css (16005/16347 rules).
   FAIL 73-github-apis, 90-adblock-network-cosmetic (other branches), 76-focus-visible (not mine). Nothing left for this task.

## Current focus
DONE. Final report delivered. Nothing in progress.

## Dead ends
- `constructor()` operation form in IDL: NOT supported by 610 generator (silently dropped -> NotConstructable). Use
  interface-level `Constructor(...)`. Also 610 IDL: NO `undefined` (use `void`); NO `= {}` default; NO `= ""` union default;
  void ops do NOT throw unless `[MayThrowException]`. ConstructorCallWith/ConstructorMayThrowException interface-line only.
  Nested `Init` struct rejected (global dict header).
- `git status --short` w/o paths times out (60s), leaves STALE index.lock -> `rm -f "$(git rev-parse --git-dir)/index.lock"`.
- grep -r over whole repo TIMES OUT -> scope to a subdir. No `cd ..`. Filter REFUSES: lowercase word `cmake` (so NOT path
  Source/cmake; `CMakeLists.txt` OK), rsync, ssh, ninja (even inside a log PATH), build_610.sh, `perl -e`.
- str_replace needs `path`; old_str must match EXACT whitespace (license block is followed by blank line -> ` */\n\n#include`).
- Runtime-gated interface ctor (EnabledAtRuntime/EnabledBySetting at interface level) => PublicName path => needs MANUAL
  WebCoreBuiltinNames.h edit. Do NOT retry; ctors plain. MANUAL-optional: add macro(BroadcastChannel)/macro(CSSStyleSheet)
  to Source/WebCore/bindings/js/WebCoreBuiltinNames.h + restore EnabledAtRuntime if pref-off hiding is wanted.
- 610 lacks: Ref::releaseNonNull, Document::makeWeakPtr, dom/WorkerGlobalScope.h, crossThreadCopy(SecurityOriginData),
  ScriptExecutionContext::securityOrigin(), std::optional/variant (use WTF::Optional/Variant). ExceptionOr = dom/ExceptionOr.h.
  TreeScope is not a Node (use .rootNode()). `RefPtr::get()` returns raw T*. WebKitLegacy files do NOT include config.h.
  Preference keys live in WebPreferenceKeysPrivate.h (not writable) -> static key in WebPreferences.mm.
- Workers not supported for BroadcastChannel (Exposed=Window only; optional per task). ObservableArray (02) NOT ported by design.
- .agent/ + agent.log untracked, do NOT commit. Keep tool output short (head/tail). Ledger must stay < ~6KB.

## Next steps
None for this task. If supervisor merges: all 12 commits on ffmpeg/web-compat-2 (fc2ef9b430..de60e2ce5e); Source/ clean;
   only .agent/ + agent.log untracked. Optional MANUAL: WebCoreBuiltinNames.h macro(BroadcastChannel)/macro(CSSStyleSheet).

## Scratch tool (works)
  /usr/bin/perl .agent/parse-check.pl Source/WebCore bindings/scripts/IDLAttributes.json <idl files...>
