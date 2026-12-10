# Task: webcore-css - make WebCore 610 parse and apply the CSS modern sites (GitHub) depend on

## Why
GitHub renders unstyled in our WebKit 610 build. Measured on its real stylesheets (tests/offline/webcore/github):
610 keeps 9731 of 16347 style rules; the two sheets wrapped in `@layer` (primer-react-css, primer-react-brand-css,
6375 rules) are dropped ENTIRELY because 610 has no cascade layers. 972 media queries use range syntax
`@media (width>=768px)` that 610 cannot parse. Flex `gap` (501 uses) and the `inset` / `margin-inline` /
`padding-block` shorthands are also missing.

## Phases (in order; finish, gate and commit each before the next)
1. CASCADE LAYERS - port upstream (reference diffs in .agent/upstream/, written against a 2021 tree: read and
   ADAPT, `git apply --3way` may work for some hunks): L1 initial support (2a08e542), L2 RuleSet Builder (506d27cc),
   L3 late sublayers (633f9c8c), L4 @layer statement before @import (6e4e8e8e), L5 layer() in @import (c4936b8f),
   L6 unlayered beats layered (e138655d), L7 layer beats its descendants (004f8cb6), L8 media queries affect layer
   order (623077bf), L9 enable by default (40adf0a4). CSSOM and revert-layer are NOT required.
   Gate: --only 1 (10-layer-blocks, 11-layer-statement) and --only github.
2. MEDIA QUERY RANGE SYNTAX - upstream did this inside a full 2022 MQ4 rewrite (too big). Instead extend 610's
   existing media-query parser (css/MediaQuery*.cpp, css/parser/MediaQueryParser*, MediaQueryExpression) so that
   `(feature OP value)`, `(value OP feature)` and `(v1 OP feature OP v2)` with OP in < <= > >= = work for the range
   features 610 already evaluates (width, height, device-width/height, aspect-ratio, device-aspect-ratio, resolution,
   color, color-index, monochrome), with and without spaces (`(width>=768px)`), mapping to the existing min-/max-
   evaluation; strict < / > must be strict (not <=). matchMedia() uses the same parser. M0-REFERENCE-mq4-feature-parsing
   shows upstream's grammar handling, for reference only. Gate: --only 20.
3. LOGICAL SHORTHANDS + INSET - port S1 (8ce07cd3, ship flow-relative shorthands and offset properties); only the
   parts 610 lacks. CSSProperties.json changes regenerate code at build time. Gate: --only 30.
4. FLEX GAP - port F1 (95d8cc92) and F2 (2dc7d03f). Gate: --only 40.
Finally the full gate, then the report.

## Writable area
Source/WebCore/css/, Source/WebCore/style/, Source/WebCore/rendering/ (flex gap only),
Source/WebCore/page/ (Settings/RuntimeEnabledFeatures for the feature switches only),
Source/WTF/Scripts/Preferences/ or Source/WebKitLegacy/mac/WebView/WebPreferences* ONLY if a feature flag must be
defaulted on. Anything else -> MANUAL item in your report. Never touch Source/WebCore/platform/graphics/ffmpeg/
(YouTube media pipeline) or Source/JavaScriptCore/.

## Offline gate (from your worktree root; FOREGROUND only, timeout up to 3600)
    ../../../tests/offline/run-webcore-gate.sh .               # build + deploy + all pages
    ../../../tests/offline/run-webcore-gate.sh . --only 20     # one test (still builds first)
    ../../../tests/offline/run-webcore-gate.sh . --no-build    # re-run pages without rebuilding
It builds the real Snow Leopard browser frameworks from YOUR worktree into ../../../build-610-webcore-css (the FIRST
build is a full WebKit build and takes a long time - run it once early and let it finish; later builds are
incremental), copies them to the 10.6 test machine and runs each page in an offscreen WebView there. Compile errors:
`grep -E ' error: ' ../../../build-610-webcore-css/gate-build.log | head`. Pages: ../../../tests/offline/webcore/css/
(all PASS on modern WebKit, all FAIL on stock 610) and webcore/github (per-sheet style-rule counts must reach 90% of
oracle-counts.json). Do not edit the tests. Never run ./build_610.sh yourself; the gate runs it.
Regression rule: rendering of everything else must not change - in particular keep the existing behaviour of
@media/min-width/max-width queries, @import, @font-face, @keyframes and @supports.

## Report
Per phase: upstream commits ported/adapted/skipped and why; gate result per test; MANUAL items.
