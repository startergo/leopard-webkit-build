FINAL REPORT

## Summary

Branch `ffmpeg/style-perf` (6 commits on top of base 39f8db4b7a), working tree clean of tracked changes. Gate page **78-custom-props-perf: PASS** (reproducibly, 4 runs; baseline was 6491 ms vs the 1000 ms limit). All required pages stay green: js 50, 55, 60, 61, 62, 70–78, 80, 86, 91 and css 10/11/20/30/40 + github-css. The gate build has **no `error:` lines and no NEW UNRESOLVED C++ SYMBOLS**.

## What was wrong

610's `RenderStyle` kept custom properties in `DataRef<StyleCustomPropertyData>` whose data was a flat `HashMap` (the base header already existed, Apple 2015). `setInheritedCustomPropertyValue` went through `DataRef::access()`, which **copies the whole map** for every element that sets any custom property — on github.com (~2000 `:root` vars from Primer + per-SVG-cell properties) that is a ~2000-entry HashMap copy per element per recalc.

## Per upstream commit

**01 — 9f3d2e40eb "Comparing styles with large but identical custom property maps is slow" — commit b3a645fc88**
- Applied: `CSSCustomPropertyValue::equals` fast path `this == &other` (css/CSSCustomPropertyValue.cpp); `StyleBuilder.cpp` applyCustomProperty uses the already-resolved `CSSCustomPropertyValue` object (`makeRef(downcast<...>(*property.cssValue[index]))`) instead of `CSSCustomPropertyValue::create(copy)` — adapted because 610's `create()` takes a value, not the 2020 upstream signature.
- Adapted: `RenderStyle::deduplicateInheritedCustomProperties(const RenderStyle&)` and the `TreeResolver::createAnimatedElementUpdate` call site (this is 610's main style path for every element, line 216, not only animated ones).
- Skipped: hunks referencing `Style::Builder::applyCustomProperty`'s 2020 `m_state.style().setInheritedCustomPropertyValue` restructuring (the 610 code differed; the same semantic is achieved via 02/03's setters).

**02 — 147e3eca97 "Reduce custom property storage …" — commit 13bbe8f853 (the core fix)**
- Rewrote `rendering/style/StyleCustomPropertyData.h` and added **new** `StyleCustomPropertyData.cpp` (in `Source/WebCore/Sources.txt` directly after `rendering/style/StyleCursorImage.cpp`). Storage: `RefPtr<StyleCustomPropertyData> m_parentValues` + `CustomPropertyValueMap m_ownValues`; lookups fall through to the parent; the copy ctor references the parent instead of copying when appropriate.
- `StyleRareInheritedData.h:100` / `StyleRareNonInheritedData.h:177` keep `DataRef<StyleCustomPropertyData> customProperties` (unchanged type, so no change needed there — the data class itself became hierarchical).
- Routed every accessor through it: `RenderStyle.h:186-187` `inheritedCustomProperties()/nonInheritedCustomProperties()` now return `const StyleCustomPropertyData&`; `getCustomProperty` (RenderStyle.h:2059); `set{Inherited,NonInherited}CustomPropertyValue` moved out-of-line to `RenderStyle.cpp` (~2325); `CSSComputedStyleDeclaration::item()` uses `findKeyAtIndex()`; `length()` uses `size()`; `RenderStyle::blend` untouched.
- Skipped: upstream's `StyleCustomPropertyData::operator==` ordering via `m_customProperties` on `RenderStyle` (610 compares through `DataRef::operator==` in the `StyleRare*Data::operator==`, which calls our `operator==` — fine).

**03 — 8b7bc22a8c "Allow using longer ancestor chains" — commit a75b03ea7f**
- Applied nearly verbatim: `maximumAncestorCount = 4`, 3-way copy-ctor decision (always reference a root with own values; flatten when `ancestorCount >= 4`; otherwise reference only if own size > 8), `m_ancestorCount`, `m_size` bookkeeping in `set()`, `operator==` with same-parent fast path, `forEachInternal` children-first with override masking, `forEach`, `findKeyAtIndex`, `size()`.
- Adapted for C++17/610: `RefPtr` has no const ctor so the parent ref uses `const_cast` with a comment justifying it (parent is immutable once shared; `set()` asserts `!m_hasChildren` in ASSERT builds). `Function<void(const ValueEntry&)>` instead of a templated `forEach`.

**Build fixes discovered by the gate**: 605bd67646 (`get()` returns `CSSCustomPropertyValue*`, matching the HashMap `MappedPeekType` that `StyleBuilderCustom.h:1883 applyInheritCustomProperty` needs for `makeRef`), ab8b080d44 (`deduplicateInheritedCustomProperties` shares the old `DataRef` by copy-assign — `Ref<T>` has no `const T&` ctor), 13c07cf778 (duplicate include tidy).

**04 — 99c39691a9 "Avoid resolving style for elements that only inherit changes" — SKIPPED.** It edits `makeprop.pl`/`CSSProperties.json` generated-code plumbing and the resolver's `ElementUpdate` paths; the target was already reached with 01–03 and the task says do it only if it adapts cleanly — not worth the regression risk on 610.

## Gate output (final run, with build)

```
PASS 50-class-features … PASS 77-url-canparse
PASS 78-custom-props-perf
PASS 80-github-repo-snapshot
FAIL 85-progressive-webm  (webm/vp9/opus canPlayType — media backend's domain, pre-existing on this branch)
PASS 86-mse-webm-regression
FAIL 90-adblock-network-cosmetic  (expected FAIL per task file)
PASS 91-adblock-allowlist
PASS 10-layer-blocks / 11-layer-statement / 20-mq-range / 30-logical-shorthands / 40-flex-gap
PASS github-css (16207/16347 style rules)
== webcore gate (style-perf): 23/25 passed
```
`grep -E ' error: ' gate-build.log` → empty; "NEW UNRESOLVED C++ SYMBOLS" → not printed (empty).

## Needs supervisor verification

1. **The 78 timing number.** The gate only prints PASS/FAIL; the page stores the measurement in `window.PERF_MS` (message "took N ms" is only shown on FAIL). ssh is blocked for me, so please run the gate's probe with expression `window.PERF_MS` on page 78 — expected well under 1000 ms vs 6491 ms baseline. If you want the actual number in the gate output, a one-line change to the gate script to print `window.PERF_MS` would make it visible for future runs.
2. Real github.com landing page on the 10.6 machine: main thread should now go idle (check with `sample` that `Document::resolveStyle → applyCustomProperty` no longer dominates); and verify computed-style enumeration of custom properties (`getComputedStyle(el).length/item(i)` for `--*` entries, e.g. in the Web Inspector's Styles pane/`CSSComputedStyleDeclaration`) since `item()` now walks the parent chain via `findKeyAtIndex`.
3. Memory: each style that sets a custom property now holds a small own map + a parent pointer instead of a full copy; chains are bounded at 4 levels. No leak risk expected (plain `RefPtr` tree, no cycles), but a quick heap check on a long browsing session would confirm.

## MANUAL items (outside writable area)

- `Source/WebCore/WebCore.xcodeproj/project.pbxproj`: add `rendering/style/StyleCustomPropertyData.cpp` (PBXFileReference, group `rendering/style`, Sources build phase of WebCore) — only needed if the supervisor's build uses the Xcode project rather than `Sources.txt`/CMake. The gate builds via `build_610.sh` and resolved the new file from `Sources.txt`, so this is likely a no-op.
