# LEDGER — yarr-modern (session 28, cont. 19). Branch ffmpeg/yarr-modern. Edit helpers ALREADY RUN — do NOT re-run: p1a..p1e, v1_*, p2a..p2e, p_q2, fix_*, instr1, v2_ec, v4, v5*, v6, n1_*, n4_backref.py, b1_port*.py, b2_port.py. Diffs in .agent/upstream/*.diff.

## Goal
Port post-610 Yarr features: phase 0 lookbehind, 1 d flag, 2 v flag, 3 dup named groups, 4 Yarr JIT Boyer-Moore search. STATUS: ALL PHASES DONE + COMMITTED. Final gates green 22/22 both modes. Final bench recorded. NEXT ACTION = FINAL REPORT (no tool call).

## Done
Commits on ffmpeg/yarr-modern (base c4a64501a8): e70b40ed9c (URLFilterParser delegate), lookbehind phase 0, 8d9618af45 (d), 87f7f59109+e3461e75e6 (v), 93f3ba587d (n1/n4/n5), e148979ed8 (b1 4bd77067), ecfe978bf5 (b2 bb136cc4). Working tree clean except .agent/, .jsc-build/, agent.log (untracked).
- n1 perf attempt (RegExp.h hasDuplicateNamedCaptureGroups) REVERTED — not upstream, fixed nothing.
- b2 correctness probe .agent/probe-b2.js (16 alternation patterns x 20 strings = 320 execs): stock == mine == oracle IDENTICAL.

## Gate status (FINAL, fresh arm64 + x86_64 builds incl. b2, --no-build)
yarr-modern 22/22 arm64-interp AND x86_64-jit (.agent/gate-final-modern.log). yarr-lookbehind 3/3 both. --only 60 1/1 both. --only 00 1/1 both. Per-phase `--only d/v/n/b` (earlier): d 15/15, v 1/1, n 20/20, b 9/9 both modes. Bare `--only b` includes baseline 50-static-blocks = PRE-EXISTING failure (stock identical).

## Bench (FINAL, x86_64, 3 interleaved runs, MIN; load 9.6-26; .agent/bench-final-{stock,mine}-{1,2,3}.log)
plain 326->299 (0.92), lookahead 117->123 (1.05), named 270->293 (1.085, within noise: stock spread 270-404), long-lit 456->454 (1.00), long-alt 988->902 (0.91), long-class 685->52 (0.08, 13x FASTER), lookbehind SyntaxError->617 (new feature).
Earlier bench-bm (b1): uni-lit ~6x faster, lit-2ch 1.8-2.5x faster, others parity.

## Current focus
FINAL REPORT. 

## Dead ends
git apply; editing from truncated output; b1_port.py / b2_port.py NOT idempotent; upstream-only APIs (std::optional, formUnion, Checked::value(), lastTermIndex(), structured bindings); lazy backTrack init for backrefs (n4 crash); single bench runs / medians under load -> min-of-N interleaved. `for (var i=0;i<i+n;++i)` never terminates. Stock 610 jsc: no `.flags`, no lookbehind literal (whole-file SyntaxError).

## Next steps
FINAL REPORT contents: per-commit table (ported/adapted/skipped), gate results per phase per mode, bench tables, MANUAL: none beyond URLFilterParser (e70b40ed9c, already in branch); gaps: v edge cases `[a-[b]]`, `[\q{abc}-]`, `[\q{abc}x]`; n2/n3 skipped; properties of strings not implemented; verboseRegExpCompilation/Bitmap::dump/JIT_COMMENT skipped; supervisor must do browser build + on-hardware test.
