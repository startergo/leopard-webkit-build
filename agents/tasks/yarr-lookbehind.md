# Task: yarr-lookbehind — RegExp lookbehind assertions in JavaScriptCore 610 (Yarr)

## Why

The browser is WebKit 610 (Safari 14 era) on Mac OS X 10.6. Modern sites and libraries use
RegExp lookbehind (`(?<=…)`, `(?<!…)`), which this engine rejects at parse time:
`SyntaxError: Invalid regular expression: invalid group specifier name`. Because regex literals are
parsed with the script, one such literal makes the entire script file fail to load.
(Named groups `(?<name>…)` already work; do not break them.)

## What to implement

1. **Parser** (YarrParser): accept `(?<=Disjunction)` and `(?<!Disjunction)`, distinguishing them
   from named groups `(?<name>…)`. Build the pattern representation with a lookbehind flag on the
   parenthetical assertion.
2. **Matching** (YarrInterpreter / bytecode): ECMAScript lookbehind semantics — the assertion body is
   matched BACKWARDS from the current position (terms evaluated right to left; captures inside are
   filled per spec: greedy quantifiers in a lookbehind consume right-to-left, so
   `/(?<=(\d+)(\d+))$/.exec("1053")` gives captures "1" and "053"); negative lookbehind succeeds when
   the body cannot match and leaves its captures undefined; backreferences inside lookbehind refer
   right-to-left per spec; nested lookahead inside lookbehind and lookbehind inside lookahead work;
   works with the `i`, `m`, `s`, `u` flags and with `^`/`$`/`\b`.
3. **JIT**: the Yarr JIT does NOT need to support lookbehind. It must reliably refuse to compile any
   pattern containing a lookbehind (set the JIT failure reason so the RegExp falls back to the
   interpreter), so patterns never mis-execute under the JIT. Patterns without lookbehind must keep
   using the JIT exactly as before.

## Design guidance

- Follow upstream WebKit's eventual lookbehind design where you know it (backward-matching term
  direction in the interpreter's ByteTerms), but correctness per the ECMAScript spec is what matters.
- Do not change behaviour of existing regex features (named groups, lookahead, unicode, sticky...).

## Writable area

ONLY `Source/JavaScriptCore/yarr/` (plus `Source/JavaScriptCore/runtime/RegExp*.cpp|h` only if the
JIT-fallback plumbing genuinely requires it). Anything else → MANUAL item in your report.

## Offline gate (you CAN and MUST run this)

From your worktree root:

    ../../../tests/offline/run-jsc-tests.sh . --only 60          # lookbehind, both modes
    ../../../tests/offline/run-jsc-tests.sh . --only 00          # baseline must stay green

It builds host JavaScriptCore shells from YOUR worktree (first build a few minutes per arch,
incremental after) and runs the tests in two modes: arm64-interp (Yarr interpreter only) and
x86_64-jit (x86_64 under Rosetta, RegExp JIT ON — this is where the JIT fallback is verified; the
test's hot loop runs a lookbehind pattern 50,000 times). Compile errors:
`tail -50 ../../../build-jsc-host/out-yarr-lookbehind/build.log`.
Read the test with `cat ../../../tests/offline/jsc/60-regexp-lookbehind.js`; do not edit tests.
The class-feature tests (10..50) belong to another task and will keep failing on your branch —
expected. Ad-hoc snippets:
    DYLD_FRAMEWORK_PATH=../../../build-jsc-host/out-yarr-lookbehind/lib JSC_useRegExpJIT=false JSC_useJIT=false \
      ../../../build-jsc-host/out-yarr-lookbehind/bin/jsc -e 'print(/(?<=\$)\d+/.exec("$42"))'

Also verify by ad-hoc runs that existing regex behaviour is unchanged (named groups, lookahead,
backreferences, unicode sets, sticky/global lastIndex) in both modes.

## Report

Parser change, interpreter design for backward matching (captures, backreferences, quantifiers),
how the JIT fallback is triggered and verified, the gate output pasted (both modes), extra cases
you tested ad hoc, and anything not covered.
