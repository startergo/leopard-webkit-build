# Task: yarr-modern — backport post-610 RegExp features and the Yarr JIT Boyer-Moore search

## Why
WebKit 610 (Safari 14 era) rejects regex syntax that modern bundles use; one such literal makes the whole
script fail to parse (SyntaxError). It also lacks upstream's Boyer-Moore search in the Yarr JIT, which makes
searching long strings much faster. Upstream implemented all of this between 2021 and 2026; port it.

## Upstream reference commits (already downloaded to .agent/upstream/ - reference diffs against a NEWER tree:
## read and ADAPT to 610, never `git apply`)
Do the phases IN ORDER; finish, gate and commit each before starting the next.
0. RE-BASE LOOKBEHIND ONTO UPSTREAM'S DESIGN (do this FIRST, before any new feature).
   BASE: your branch ffmpeg/yarr-modern starts from ffmpeg/yarr-lookbehind (NOT merged yet): 4 commits - parser
   2f047c9dad, interpreter TypeBackward* 1c6518f355, JIT refusal 89a77fe431, hang fix c898fdbb76. That home-grown
   interpreter design still has REAL wrong results with alternation of different lengths inside a lookbehind:
     /(?<=ab|c)def|cdef/.exec("abcdef")      -> got ["cdef"], expected ["def"]
     /(?<=(a|bc)(d|efg))h/.exec("bcdefgh")    -> got null,    expected ["h","bc","efg"]
   Phase 0 must fix these by replacing that design. Reference material from the previous worker (read only, do not
   apply blindly): .agent/upstream/ref-old-lookbehind/ (its final ledger, its uncommitted 02/04/05 adaptation patch,
   its case list v0405.js - many expectations there were checked against the oracle).
   The merged lookbehind (from branch ffmpeg/yarr-lookbehind) uses a home-grown design: 13 separate
   `ByteTerm::TypeBackward*` term types with their own match/backtrack code. Upstream (01-lookbehind-impl-174931.diff,
   46e6b3f9) instead gives every ByteTerm a `m_matchDirection` (Forward/Backward) and makes the existing term handlers
   direction-aware. Every later upstream Yarr commit in this task (n1 references matchDirection 39x, v1 16x, b2 1x)
   and every later upstream lookbehind fix is written against upstream's design.
   Port 01 FAITHFULLY (adapted only where 610 APIs differ), then re-apply the merged follow-ups the upstream way:
   02 lookaround capture-clear (cbde560a), 03 greedy backref backtrack (c654724c), 04 (8e5b3f57), 05 (fafab413) -
   all copied to .agent/upstream/. REMOVE every TypeBackward* term type and its handlers; no duplicate backward copies
   of forward logic may remain (`grep -n TypeBackward Source/JavaScriptCore/yarr/` must be empty at the end).
   Keep the parser/pattern side (lookbehind flag, JIT refusal of lookbehind patterns) unless upstream's differs in a way
   later commits depend on. Behaviour must be IDENTICAL or better: gate --only 60, --only 00, --upstream yarr-lookbehind
   in BOTH modes, plus the bug-B repro /(?<=(a{2})\1)x/.exec("aaaax") must not hang (run under `perl -e 'alarm 10; ...'`),
   plus tests/offline/bench/regex-bench.js lookbehind line no slower than before (record before/after).
   Commit phase 0 in logical pieces before starting phase 1.
1. `d` flag / match indices (hasIndices):   d1-match-indices (7e63c11f), d2-match-indices-fixes (b4d403b0)
2. `v` flag (unicodeSets, set notation, properties of strings):
   v1-vflag (270c8244), v2..v6 follow-up fixes (30c8a2c9, 1fe6b1dc, 825b9eb2, 7adb2e46, 1088aa8b).
   Properties of strings (\p{RGI_Emoji} etc.) need Unicode sequence data: port it if the needed tables are in
   the diff or generatable from data in the tree; otherwise implement everything else and report the gap.
3. Duplicate named capture groups:   n1 (9ed7d9c4), n2 (126b01e1), n3 (93db8886), n4 crash fix (c928bfc4),
   n5 heap-overflow fix (e5368156) - n4/n5 are SECURITY-relevant, port them with n1.
4. Yarr JIT Boyer-Moore search:   b1 (4bd77067, bug 228301), b2 (bb136cc4). Performance only: must not change
   any match result; patterns the JIT currently declines must keep falling back exactly as before.

## Writable area
Source/JavaScriptCore/yarr/, Source/JavaScriptCore/runtime/RegExp*.{cpp,h},
Source/JavaScriptCore/runtime/StringPrototype.cpp, Source/JavaScriptCore/runtime/CommonIdentifiers.h,
Source/JavaScriptCore/builtins/RegExpPrototype.js, Source/JavaScriptCore/builtins/StringPrototype.js,
Source/WTF/wtf/ (only for helpers a commit genuinely adds, e.g. BitSet/Vector utilities).
Source/WebCore/contentextensions/URLFilterParser.cpp: it is a Yarr parser DELEGATE (class PatternParser). Whenever
an upstream commit changes a delegate callback signature in YarrParser.h (upstream diffs include the matching
URLFilterParser.cpp hunk), apply that hunk too - the host gate does not compile WebCore, the browser build does
(2026-11-30: the phase-0 merge broke the browser build exactly this way; fixed in 40b698b715).
DFG/FTL/JIT intrinsics (dfg/, ftl/, jit/): touch ONLY to make them fall back to the generic path for the new
flags (e.g. hasIndices exec must not take an intrinsic fast path that ignores indices) - never add new fast paths.
Anything else -> MANUAL item in your report.

## Offline gate (run after every phase, from the worktree root)
Run every gate in the FOREGROUND with run_shell timeout up to 3600 s (a full x86_64 rebuild can take >30 min under
load); never nohup/& (you lose the output and start duplicate builds; build.sh refuses a 2nd build of the same dir).
    ../../../tests/offline/run-jsc-tests.sh . --upstream yarr-modern            # upstream stress tests, both modes
    ../../../tests/offline/run-jsc-tests.sh . --upstream yarr-modern --only d1  # one phase (prefix d/v/n/b)
    ../../../tests/offline/run-jsc-tests.sh . --upstream yarr-lookbehind        # phase 0 + every phase after
    ../../../tests/offline/run-jsc-tests.sh . --only 00                          # baseline must stay green
    ../../../tests/offline/run-jsc-tests.sh . --only 60                          # lookbehind must stay green
    ../../../tests/offline/run-jsc-tests.sh . --upstream yarr-lookbehind         # lookbehind upstream tests
Stock 610 passes 5/22 of yarr-modern (the b1/b2 correctness tests): those must keep passing. Target: 22/22 in both
modes. Tests that fail on the macOS system jsc were removed (kept in tests/offline/jsc-upstream/_oracle-fails/ for
reference). Do not edit tests. Oracle for ad-hoc checks:
/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc
Speed (phase 4, and once at the end): run tests/offline/bench/regex-bench.js with the x86_64 build of your
worktree and with ../../../build-jsc-host/out-main-x86_64 (stock), both via
`DYLD_FRAMEWORK_PATH=<out>/lib arch -x86_64 <out>/bin/jsc ../../../tests/offline/bench/regex-bench.js`;
no line may get slower beyond noise (~10%); record both tables in the ledger and the report.

## Report
Phase 0: what was replaced (term types removed, functions changed), before/after benchmark. Per upstream commit: ported / adapted / skipped (why); gate results per phase per mode; benchmark tables;
MANUAL items; known gaps.
