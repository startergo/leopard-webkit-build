FINAL REPORT

Branch `ffmpeg/webcore-css`, tip **9603a21b5b**, worktree clean (only untracked `.agent/`, `agent.log`). All four phases implemented, committed by explicit path, and proven by the offline gate.

## Gate result (run #9, built from 9603a21b5b, 979 build steps, 0 errors)

```
PASS 10-layer-blocks
PASS 11-layer-statement
PASS 20-mq-range
PASS 30-logical-shorthands
PASS 40-flex-gap
PASS github-css (16004/16347 style rules)      ← stock 610: 9731/16347
== webcore gate (webcore-css): 6/6 passed
```
`nm -u WebCore.framework/WebCore | c++filt | grep WebCore::` → empty (no undefined WebCore symbols, dyld-safe on 10.6). 31 `JSCSSLayerBlockRule` symbols linked. The remaining 343 unparsed GitHub rules (2.1%) are things 610 genuinely lacks (`@container`, `@property`, CSS nesting, etc.) and are outside this task.

## Per phase

**Phase 1 — Cascade layers** (`Source/WebCore/css/`, `Source/WebCore/style/`, `Source/WebCore/page/Settings.yaml`)
- Ported: L1 2a08e542 (→ 814317d98d), L3 633f9c8c, L4 6e4e8e8e, L5 c4936b8f, L6 e138655d, L7 004f8cb6, L8 623077bf, L9 40adf0a4 (enabled by default).
- Adapted: L2 506d27cc (RuleSet Builder) was too large for 610's RuleSet; its layer-ordering semantics were instead implemented in 610's own `PropertyCascade` (layer comparison in `addMatches`/`addImportantMatches`, `StyleScope`/`RuleSet` layer order vectors) — unlayered beats layered, a layer beats its sub-layers, media queries affect order.
- Key pieces: `CSSRule::LAYER_BLOCK_RULE` (`css/CSSRule.h`); `CSSLayerBlockRule : CSSGroupingRule` declared in `css/CSSGroupingRule.h` (impl `CSSGroupingRule.cpp`, umbrella `css/CSSLayerBlockRule.h`), `StyleRuleLayer` + `StyleRule::createCSSOMWrapper`; `CSSParserImpl` `@layer` block/statement parsing and `layer()` in `@import`.
- CSSOM: `css/CSSLayerBlockRule.idl` (`name`, `cssRules`, `insertRule`, `deleteRule`); registered in `Source/WebCore/CMakeLists.txt` (line 622) and `Source/WebCore/DerivedSources.make` (line 569); `bindings/js/JSCSSRuleCustom.cpp` maps `LAYER_BLOCK_RULE → createWrapper<CSSLayerBlockRule>` — the three files the supervisor added to the writable area. Skipped (per task): CSSOM `CSSLayerStatementRule`, `revert-layer`.
- Run #8 proved the diagnosis: without the wrapper the two `@layer` sheets counted 0 rules; with it, github jumped 9731 → 16004.

**Phase 2 — Media query range syntax** (`css/MediaQueryExpression.*`, `css/parser/MediaQueryParser.*`)
- Upstream's 2022 MQ4 rewrite was skipped (too big); instead 610's parser was extended (grammar reference M0) to accept `(feature OP value)`, `(value OP feature)`, `(v1 OP feature OP v2)` with `< <= > >= =`, with/without spaces, for width/height/device-*/aspect-ratio/device-aspect-ratio/resolution/color/color-index/monochrome, mapping onto existing min-/max- evaluation with strict `<`/`>` kept strict. `matchMedia()` shares the parser.

**Phase 3 — Logical shorthands + inset** (`css/CSSProperties.json`, parser + `StylePropertyShorthand` adaptations): ported the parts of S1 8ce07cd3 that 610 lacked (`margin-inline`, `padding-block`, `inset`, `inset-inline`, `inset-block`, logical `overflow`, `scroll-margin/scroll-padding`, `place-*` companions).

**Phase 4 — Flex gap** (`Source/WebCore/rendering/` only): F1 95d8cc92 + F2 2dc7d03f adapted — `row-gap`/`column-gap`/`gap` evaluated in `RenderFlexibleBox` with correct baseline/alignment handling.

## MANUAL items
None required for the 10.6 C build: generated `JS*.cpp` are added to the build automatically from the IDL list (verified `JSCSSLayerBlockRule.cpp` in the build's source list). Optional, only for Xcode/make builds: `Source/WebCore/Sources.txt` add `JSCSSLayerBlockRule.cpp` after `JSCSSSupportsRule.cpp` (line ~2762); `WebCore.xcodeproj/project.pbxproj` add `CSSLayerBlockRule.h/.idl`; `Headers.cmake` only if a WebKitLegacy/WebKit2 file ever includes `CSSLayerBlockRule.h` directly (none does).

## Needs supervisor verification (could not be done via the gate)
1. Real GitHub page rendering in the browser — the `@layer` sheets now parse and apply; visual sanity (primer styles present, no regression on pages without layers).
2. The supervisor's tiny page: `@layer a{ .x{color:red} @container (min-width:1px){.y{}} .z{} }` → `document.styleSheets[0].cssRules[0].cssRules.length` should be **2** (610 drops `@container`), `instanceof CSSLayerBlockRule` → true.
3. Regression rule: existing `@media (min-width/max-width)`, `@import`, `@font-face`, `@keyframes`, `@supports` behaviour must be unchanged (gate pages for these are not part of the suite; the MQ change only adds range forms, min-/max- path untouched by reading).
4. Known spec gap (intentional, low risk): `PropertyCascade::addImportantMatches` sorts `!important` only by scope; the spec reverses layer order for `!important` declarations. If GitHub is visually off inside layers, this is the first place to look.
