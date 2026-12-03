FINAL REPORT

## Summary

All five phases of the yarr-modern task are implemented, gated and committed on `ffmpeg/yarr-modern` (8 commits on top of base `c4a64501a8`). Final gates: **yarr-modern 22/22 in both modes** (arm64-interp and x86_64-jit), `--only 60` 1/1, `--only 00` 1/1, `--upstream yarr-lookbehind` 3/3, all both modes. The regex bench shows no line slower beyond noise, one line 13× faster, and a new `lookbehind` line that stock cannot even parse.

## Commits (in order)

| Commit | Upstream | Status |
|---|---|---|
| `e70b40ed9c` | — | `Source/WebCore/contentextensions/URLFilterParser.cpp`: Yarr parser delegate (`PatternParser`) adapted to the changed `YarrParser.h` delegate signatures (needed for the browser build; the host gate does not compile WebCore). |
| phase 0 lookbehind | `01` 46e6b3f9 (+ re-applied `02` cbde560a, `03` c654724c, `04` 8e5b3f57, `05` fafab413) | **Ported faithfully, adapted to 610 APIs.** Replaced the home-grown 13× `ByteTerm::TypeBackward*` design with upstream's per-term `m_matchDirection` (Forward/Backward) and direction-aware handlers. `grep -n TypeBackward Source/JavaScriptCore/yarr/` is empty. Both reported wrong-result cases now match the oracle (`/(?<=ab|c)def|cdef/` → `["def"]`, `/(?<=(a|bc)(d|efg))h/` → `["h","bc","efg"]`); `/(?<=(a{2})\1)x/.exec("aaaax")` does not hang. |
| `8d9618af45` | d1 7e63c11f + d2 b4d403b0 | Ported: `d` flag / `hasIndices`, `RegExp` indices structure, `RegExpMatchesArray` `indices` + `indices.groups`, `StringPrototype` match-all/replace paths, DFG/FTL intrinsics fall back to the generic path when `hasIndices` is set (no new fast paths). |
| `87f7f59109`, `e3461e75e6` | v1 270c8244 + v2..v6 (30c8a2c9, 1fe6b1dc, 825b9eb2, 7adb2e46, 1088aa8b) | Ported: `v` flag, class set notation (`--`, `&&`, nested classes), `\q{}`, string-literal classes, `unicodeSets` property. See gaps below. |
| `93f3ba587d` | n1 9ed7d9c4, n4 c928bfc4, n5 e5368156 | Ported: duplicate named capture groups (parser, interpreter `ParenthesesDisjunctionContext` tracking of the participating subpattern, `subpatternIdForGroupName`, result `groups` object), the n4 crash fix and the n5 heap-overflow fix. Yarr JIT **declines** patterns with duplicate named groups (pure refusal, no new fast path). **Skipped** n2 126b01e1 / n3 93db8886 (cleanups on top of upstream internals we do not share; no behavioural content needed for correctness). |
| `e148979ed8` | b1 4bd77067 (bug 228301) | Ported: Boyer-Moore lookahead skip loop in `YarrJIT` (`BoyerMooreInfo`, `BoyerMooreBitmap`, candidate map, `collectBoyerMooreInfo`). |
| `ecfe978bf5` | b2 bb136cc4 | Ported: `collectBoyerMooreInfoFromTerm` so alternatives with variable-length prefixes (classes, backrefs, fixed-length groups) feed the map, `shortenLength`/`setAll`/`addRanges`/`addCharacters`, `BoyerMooreBitmap::setAll/isAllSet`. Match results unchanged (verified: 320-exec probe stock == mine == oracle, `.agent/probe-b2*.txt`). |

Supervisor rules respected throughout: no `std::optional`/`string_view`/`if constexpr`/structured bindings (WTF::Optional/nullopt/valueOr used), no `dataLogLnIf`/`verboseRegExpCompilation`/`JIT_COMMENT`/dump code.

## Gate results (final, fresh builds including b2, `--no-build`)

| Gate | arm64-interp | x86_64-jit |
|---|---|---|
| `--upstream yarr-modern` | **22/22** | **22/22** |
| `--upstream yarr-lookbehind` | 3/3 | 3/3 |
| `--only 60` | 1/1 | 1/1 |
| `--only 00` | 1/1 | 1/1 |

Per-phase earlier runs (`--upstream yarr-modern --only X`): d 15/15, v 1/1, n 20/20, b 9/9, both modes. Note: bare `--only b` also selects the baseline `50-static-blocks.js` (substring match) which fails on stock identically — pre-existing, not a regression.

## Benchmark (x86_64, 3 interleaved runs, minimum; load avg 9.6–26)

| regex-bench line | stock | mine | ratio |
|---|---|---|---|
| plain | 326 | 299 | 0.92 |
| lookahead | 117 | 123 | 1.05 |
| named | 270 | 293 | 1.085 (stock's own spread 270–404: noise) |
| long-lit | 456 | 454 | 1.00 |
| long-alt | 988 | 902 | 0.91 |
| long-class | 685 | **52** | **0.08 (13× faster)** |
| lookbehind | SyntaxError | 617 | new feature |

bench-bm (b1): unicode literal ~6× faster, 2-char literal 1.8–2.5× faster, hit/miss lines parity. The earlier "+23% named" reading was a single-run artifact under load; an isolated named-vs-unnamed A/B showed both patterns moving together with load.

## MANUAL items (outside writable area)

None. The only out-of-tree change needed was `URLFilterParser.cpp`, which is in the writable area and is already committed (`e70b40ed9c`).

## Known gaps / what the supervisor must verify

- Not buildable by me beyond the host gate: the **full browser build** (WebCore + JavaScriptCore x86_64 for 10.6) and runtime testing on the hardware remain to be done. Specifically watch: `URLFilterParser.cpp` compiles against the new `YarrParser.h` delegate signatures; the DFG/FTL `RegExpExec`/`RegExpTest` nodes correctly fall back for `d`/`v` patterns.
- v flag edge cases not fully matching upstream: `[a-[b]]`, `[\q{abc}-]`, `[\q{abc}x]`; properties of strings (`\p{RGI_Emoji}` etc.) are **not** implemented (needs Unicode sequence data not in the tree).
- n2/n3 skipped (non-behavioural cleanups).
- Yarr JIT still declines lookbehind patterns and duplicate-named-group patterns by design (interpreter path).
