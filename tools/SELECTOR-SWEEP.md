# The 10.7+ Selector Abort Class — Methodology, Tools, and Rules

The leopard-webkit-build port compiles against the 10.6 SDK **plus overlay
headers** (`build/overlay-includes/`, the 10.7-supplement shims). The
overlays declare modern AppKit/Foundation/PDFKit interfaces so upstream
WebKit 610 sources compile unmodified — which means **the compiler cannot
catch a selector that doesn't exist on 10.6**. At runtime such a send is
`doesNotRecognizeSelector:` → `NSInvalidArgumentException` → `SIGABRT`.

Examples this class has produced (all found by crash reports or sweeps):
`+[NSColor labelColor]` (10.10, every link drag), `+[NSCursor
IBeamCursorForVerticalLayout]` (10.7, CSS `cursor: vertical-text`),
`-[PDFView documentScrollView]` (10.7, every PDF open),
`-[NSURLConnection currentRequest]` (10.8, HTTP redirect path).

Everything here is machine-agnostic: paths are repo-relative or stock
Apple system paths, and the only external dependency is *some* reachable
10.6 x86_64 host (real or VM) when a live runtime check is needed.

## 1. When to sweep

- After bumping `sources_610` to a newer upstream WebKit.
- After adding/refreshing overlay headers.
- After porting new upstream TUs into `platform/{cocoa,mac,...}` or
  `WebKitLegacy/mac`.
- Any time an `NSInvalidArgumentException` crash report arrives — the
  selector named in `reason:` is the send to fix (usually immediately
  obvious from the crashed frame).

## 2. The runtime universe (what 10.6 can actually answer)

The universe is the `strings` output of the stock frameworks Safari 5.0.5
loads, plus the Safari binary itself. These are Apple system files —
identical on every 10.6.8 install — so the generated cache
(`tools/10.6-runtime-universe.txt`) is committed and the default sweep
runs offline. The framework list lives in `selector-sweep.sh`
(`SYS_FRAMEWORKS`): AppKit, Foundation, QuartzCore, CoreData, CoreText,
ApplicationServices (+HIServices), **SecurityInterface**, **Quartz/PDFKit**,
Quartz, ImageIO, system WebKit.

Regenerate (e.g. for a different 10.6 point release) from any ssh-able
10.6 machine:

    SWEEP_TARGET=<ssh-destination> tools/selector-sweep.sh --refresh-universe

**Three artifacts the method has (all handled):**

1. *Colon storage* — single-part selectors are stored **with** the colon
   (`deleteCookie:`), so an exact-match diff without the colon produces
   false "missing" verdicts. The sweep script checks both forms.
2. *Framework coverage* — anything outside the universe list yields false
   candidates (SecurityInterface and PDFKit caused two). When a candidate
   looks wrong, check whether its framework is in the list before trusting
   the diff.
3. *Short selectors* — `strings` skips strings under 4 characters, so
   ancient 3-char selectors (`set`, `add`, `copy`) look "missing". The
   runtime probe settles them (`OK-CLASS NSMutableSet set`).

When any verdict matters, confirm with the runtime probe (§3) — it is
authoritative; the strings diff is only the cheap pre-filter. Note the
probe prints harmless `__NSAutoreleaseNoPool` warnings from framework
`dlopen` initialization; stdout verdicts are unaffected.

## 3. Ground truth: the runtime probe

`selector-probe.m` is a pure-C + objc-runtime tool (no framework link
dependencies, so it cannot itself trigger the abort class; it `dlopen`s
the framework set because ObjC classes only resolve in-process). Build it
on any macOS host with a 10.6 SDK — the port already ships one:

    cc -arch x86_64 -mmacosx-version-min=10.6 \
       -isysroot sdk/MacOSX-SDKs/MacOSX10.6.sdk \
       tools/selector-probe.m -o selector-probe -lobjc

Copy it to a 10.6 target and feed it `ClassName selector` lines:

    scp selector-probe <target>:
    ssh <target> ./selector-probe <<'EOF'
    NSColor labelColor
    NSColor controlTextColor
    NSCursor IBeamCursorForVerticalLayout
    PDFView documentScrollView
    NSURLConnection currentRequest
    NSHTTPCookieStorage deleteCookie:
    EOF

Verdicts: `MISSING-CLASS` / `MISSING-SEL` = the send would abort on 10.6;
`OK-CLASS` (class method) / `OK-INSTANCE` (instance method) = safe. This
is authoritative — strings diffs are only the cheap pre-filter.

## 4. Running the sweep

    tools/selector-sweep.sh

Pipeline: our-framework strings → colon-aware universe diff → intersect
with tokens from the ObjC platform sources → extract send sites →
subtract `selector-sweep-safe.txt` → report
(`tools/selector-sweep-report.txt`) with two sections:

- **NEW UNGUARDED CANDIDATES** — sends to system classes
  (`NS*`/`CA*`/`CI*`/`CT*`/`AV*`/`SF*`/`QL*`…) of selectors absent from
  the 10.6 runtime. Each needs classification.
- **UNRESOLVED** — sends through variables (receiver type not visible on
  the line). `self`/`super` and `Web*`/`DOM*` receivers are already
  excluded as ours; eyeball the rest by looking up the receiver's type.

Classification categories (the manual step — ~300 hits collapsed to 3
real ones in the 2026-09-07 sweep):

| Category | Meaning | Example |
|---|---|---|
| PROBED | call site already has `respondsToSelector:` + fallback | `labelColor` |
| GATED | compiled out (`__MAC_OS_X_VERSION_MIN_REQUIRED`, `LEOPARD_WEBKIT`, `HAVE(...)`) | NSAppearance family |
| OURS | method on our own class/category/overlay shim | `shouldRequestCandidates`, `CGContext` |
| UNREACHABLE | call site can't execute on 10.6 | `standardQuickLookMenuItem` (Force Touch) |
| WRAPPED | inside `BEGIN/END_BLOCK_OBJC_EXCEPTIONS` | `_linenPatternImage` |
| NIL-SAFE | receiver is nil on 10.6 (messaging nil = no-op) | scroller-imp machinery |
| SOFT-LINKED | soft-linked class; absent → nil | `WebFilterEvaluator` |
| PRESENT-106 | actually exists on 10.6 (artifact) | `deleteCookie:` |

Everything that is none of those is a **real abort**: fix it, then add the
selector to `selector-sweep-safe.txt` with the category so it never
re-surfaces.

## 5. The fix pattern

Probe with a 10.6-available fallback; keep semantics close:

```objc
// [leopard] +[NSCursor IBeamCursorForVerticalLayout] is 10.7+; probe and
// fall back so CSS cursor:vertical-text doesn't abort on 10.6.
m_platformCursor = [NSCursor respondsToSelector:@selector(IBeamCursorForVerticalLayout)]
    ? [NSCursor IBeamCursorForVerticalLayout] : [NSCursor IBeamCursor];
```

Rules for new platform code (enforced by review, not by the compiler):

- Any `NS*` / `CA*` / `CI*` / `CT*` / `AV*` / `SF*` / `QL*` send added to
  `platform/**` or `WebKitLegacy/mac` **must** either be verified against
  the cached universe / runtime probe, or carry the probe pattern.
- Don't "fix" by deleting functionality when a fallback exists — 10.6
  usually has a semantically close equivalent (`controlTextColor` for
  `labelColor`, `graphicsPort` for `NSGraphicsContext.CGContext` — the
  latter handled by the overlay category).
- When the fallback changes behavior (e.g. `firstRequest` for
  `currentRequest` on redirects), say so in the comment.
- Prefer a semantic fallback over an availability probe of a *different*
  API without checking it — the sweep once "fixed" `currentRequest` with
  `originalRequest`, which the probe then showed is also 10.8+.

## 6. History

- 2026-09-07: full sweep after the `labelColor` link-drag abort; 3 real
  sites fixed (`ba4a819023`), ~300 classified safe, tooling + this doc
  created. First tool-driven pass caught `_timingData` (unguarded, on the
  every-response path) and the `originalRequest` fallback bug; final run:
  NEW UNGUARDED CANDIDATES: 0.
- Earlier probe fixes: `_lp_simplifiedDisplayString`, the four semantic
  label colors, `_schemeWasUpgradedDueToDynamicHSTS`,
  `isDirectionInvertedFromDevice`, `_stateAnimationRunning`,
  `accessibilityDisplayShould{InvertColors,ReduceMotion}`, `setAppearance:`.
