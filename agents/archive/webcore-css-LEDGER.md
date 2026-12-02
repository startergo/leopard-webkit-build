# LEDGER — webcore-css (branch ffmpeg/webcore-css, worktree sources_610/wt/webcore-css)

## Goal
WebKit 610 must parse/apply the CSS GitHub needs; proven by gate `../../../tests/offline/run-webcore-gate.sh . [--only PAT] [--no-build]` (cwd worktree root). Builds into ../../../build-610-webcore-css, deploys to 10.6 (slmacpro), runs pages in WebView 1280x1024.
Pages: 10-layer-blocks, 11-layer-statement, 20-mq-range, 30-logical-shorthands, 40-flex-gap, github (per-sheet style-rule count via CSSOM >=90% of oracle-counts.json).
STATUS: ALL 4 PHASES DONE + COMMITTED; GATE 6/6 PASS (run #9, tree 9603a21b5b). ONLY REMAINING WORK: FINAL REPORT (reply without tool calls, first line exactly `FINAL REPORT`).

## TOOLING FACTS
- Gate detached: `(nohup ../../../tests/offline/run-webcore-gate.sh . [--no-build] > .agent/gate-runN.log 2>&1 &)`; results `grep -n "PASS\|FAIL\|==" .agent/gate-runN.log`. Full rebuild ~2.5h.
- Tool refuses build-tool words in any case variant, even inside python heredocs / grep args.
- `git log --all`/`git merge-base` time out. Stock tree = 31091ac464. .agent/ and agent.log untracked (do not commit).
- IDL build lists: Source/WebCore/CMakeLists.txt WebCore_NON_SVG_IDL_FILES + Source/WebCore/DerivedSources.make. Generated JS*.cpp auto-added to the build from the IDL list (Sources.txt not needed for the C build system here; it IS needed for Xcode/make builds).
- DO NOT make css/CSSGroupingRule.h include new headers (Headers.cmake not writable; WebKitLegacy uses ForwardingHeaders copy) - run #7 build break.

## Done (all committed, explicit paths; branch tip 9603a21b5b)
PHASE 1 cascade layers (upstream L1 2a08e542 ported 814317d98d; L2 RuleSet::Builder too big => adapted layer ordering into 610's PropertyCascade; L3 633f9c8c, L4 6e4e8e8e, L5 c4936b8f, L6 e138655d, L7 004f8cb6, L8 623077bf ported; L9 enabled by default via Settings.yaml). CSSRule::LAYER_BLOCK_RULE=13; CSSLayerBlockRule : CSSGroupingRule (declared css/CSSGroupingRule.h, impl css/CSSGroupingRule.cpp, umbrella css/CSSLayerBlockRule.h); StyleRule::createCSSOMWrapper; CSSParserImpl @layer block + statement; @layer() in @import.
  CSSOM: 449f8f26c5 css/CSSLayerBlockRule.idl; 92b25600e3 + 48c907df5e headers; 9603a21b5b IDL registered in CMakeLists.txt(622)/DerivedSources.make(569) + bindings/js/JSCSSRuleCustom.cpp (LAYER_BLOCK_RULE -> createWrapper<CSSLayerBlockRule>) [writable area extended by supervisor for these 3 files].
PHASE 2 MQ range syntax: css/MediaQueryExpression + css/parser/MediaQueryParser (adapted from M0 grammar), commits through d749f39748 (inline mediaFeature()/value(), isValid()).
PHASE 3 logical shorthands + inset (S1 8ce07cd3 adapted) and PHASE 4 flex gap (F1 95d8cc92, F2 2dc7d03f adapted): committed; gate 30/40 PASS.

## Gate status (RUN #9, final)
BUILD OK (0 errors, 979 steps). PASS 10-layer-blocks, 11-layer-statement, 20-mq-range, 30-logical-shorthands, 40-flex-gap, github-css 16004/16347 (97.9%; stock 610 = 9731). "== webcore gate (webcore-css): 6/6 passed".
nm -u WebCore.framework/WebCore | c++filt | grep WebCore:: => EMPTY (dyld-safe). 31 JSCSSLayerBlockRule symbols linked.

## Current focus
Writing the FINAL REPORT.

## Dead ends
- L2 RuleSet::Builder port too big. Tokenizer change for <=/>= reverted. Run #2 "github PASS" with L1-L8 only not reproducible (wrapper was missing). 2 interfaces in one IDL doc: generator ignores 2nd.

## Next steps
1. FINAL REPORT: per phase ported/adapted/skipped + gate per test; MANUAL items: NONE required for the 10.6 build (optional, Xcode/make builds only: Source/WebCore/Sources.txt add `JSCSSLayerBlockRule.cpp` after `JSCSSSupportsRule.cpp`; WebCore.xcodeproj add CSSLayerBlockRule.h/.idl; Headers.cmake only if WebKitLegacy/WebKit2 ever include CSSLayerBlockRule.h directly).
2. Supervisor runtime verification: real GitHub page rendering (styling from @layer sheets now applied), supervisor's tiny page (`@layer a{ .x{color:red} @container (min-width:1px){.y{}} .z{} }` => cssRules[0].cssRules.length 2, instanceof CSSLayerBlockRule true - @container dropped by 610), regressions in @media min/max, @import, @font-face, @keyframes, @supports; known spec gap: !important declarations sorted only by scope in PropertyCascade::addImportantMatches (spec reverses layer order for !important).
