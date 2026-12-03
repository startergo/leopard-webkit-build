# Task: style-perf - make style recalc with many CSS custom properties fast (github.com hangs 610)

## Why
github.com's landing page now renders on 610 but freezes Safari: `sample` of the 10.6 Safari process shows the main
thread permanently inside Page::updateRendering -> Document::resolveStyle -> TreeResolver -> Style::Builder::
applyCustomProperty -> RenderStyle::setInheritedCustomPropertyValue -> HashTable copy (fastZeroedMalloc/bzero).
GitHub's Primer CSS defines ~2000 custom properties on :root and animated SVG cells each set their own; 610 copies the
whole inherited custom-property HashMap into every element that sets one, on every recalc. A frame never finishes, so the
Web Inspector and navigation never get the main thread.
Gate page 78-custom-props-perf reproduces it: 20 forced recalcs of 1500 elements (each with style="--c:N") under 2000
:root variables. 610 on the 10.6 Mac Pro: 6491 ms. Modern WebKit (M-series host): 24 ms. Target on the 10.6 machine: < 1000 ms
(the page's limit); report the number you reach.

## Upstream (in .agent/upstream/, LayoutTests/ChangeLog stripped; adapt by reading, apply in order)
  01-compare-large-custom-property-maps  9f3d2e40eb (2020-09-08) Comparing styles with large but identical custom property maps is slow
  02-hierarchical-custom-property-storage 147e3eca97 (2023-02-15) Reduce custom property storage for sites with large numbers of
        custom properties on the root: new StyleCustomPropertyData that points at its parent's data instead of copying it.
        This is the core fix. 610's RenderStyle keeps custom properties in StyleRareInheritedData/StyleRareNonInheritedData
        as HashMap<AtomString, RefPtr<CSSCustomPropertyValue>> (CustomPropertyValueMap); introduce StyleCustomPropertyData
        (DataRef-shared, with parent pointer + own map) for both inherited and non-inherited custom properties and route every
        accessor (customProperties(), getCustomProperty, setInheritedCustomPropertyValue, setNonInheritedCustomPropertyValue,
        inheritedCustomProperties(), nonInheritedCustomProperties(), ComputedStyle/CSSComputedStyleDeclaration enumeration,
        StyleBuilderCustom, RenderStyle equality/diff) through it.
  03-longer-ancestor-chains               8b7bc22a8c (2023-09-03) Allow using longer ancestor chains in StyleCustomPropertyData
  04-skip-resolving-inherit-only-children 99c39691a9 (2022-05-08) Avoid resolving style for elements that only inherit changes
        from parent - OPTIONAL: do it only after 01-03 pass the gate, and only if it adapts cleanly (it touches makeprop.pl and
        CSSProperties.json); otherwise skip and say why.
Commit after each upstream commit (or logical step): git add <explicit paths> && git commit -m "style-perf: NN <title> (<sha>)"

## 10.6 / 610 constraints
No std::optional / value_or / std::variant / C++17 library features: use WTF::Optional / valueOr / WTF::Variant. No C++20
(upstream 2023 code uses `= default` operator==, designated initializers, `auto` params, concepts: rewrite for C++17 compiler
with 610 idioms). New .cpp in Sources.txt. Frameworks link with -undefined dynamic_lookup: the gate's "NEW UNRESOLVED C++
SYMBOLS" list must stay empty.

## Writable area
Source/WebCore/rendering/style/ (RenderStyle*, StyleRareInheritedData*, StyleRareNonInheritedData*, new StyleCustomPropertyData*,
StyleInheritedData*), Source/WebCore/style/ (StyleBuilder*, StyleTreeResolver*, StyleChange*, StyleBuilderState*, Styleable*,
StyleResolver* only where custom properties are read/written), Source/WebCore/css/ (CSSCustomPropertyValue*,
CSSComputedStyleDeclaration*, CSSVariableReferenceValue*, makeprop.pl / CSSProperties.json only for step 04),
Source/WebCore/Sources.txt. NEVER touch Source/WebCore/platform/graphics/ffmpeg/ or Source/JavaScriptCore/. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all                          # build + deploy + all pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 78 --no-build      # the perf page only
Must stay PASS: every js page 50-77 and 80, 91, css 10/11/20/30/40 + github-css (github-css checks computed custom
properties/var() on a real GitHub snapshot - correctness matters as much as speed). Expected FAIL (other branch): 90.
Target: 78-custom-props-perf PASS. Compile errors: `grep -E ' error: ' ../../../build-610-style-perf/gate-build.log | head`.
A crash ("no result / crash"): you cannot ssh - write it in the ledger; the supervisor pulls the crash log.
Do not edit tests. Never run ./build_610.sh yourself; the gate runs it. The first build is a full WebKit build.

## Report
Per upstream commit: applied / adapted / skipped hunks and why; the 78 timing before/after; gate output; MANUAL items.
