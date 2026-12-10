# Task: jsc-class-upstream - port upstream WebKit's class-feature commits into JavaScriptCore 610, IN ORDER

## Why
Modern bundles use class fields, private members (#x), `#x in obj` and `static { }` blocks; 610 (snapshot of
2020-06-08) only has public instance fields, so such a script fails to parse entirely. Upstream WebKit implemented these
step by step starting days after our snapshot. A previous from-scratch attempt (branch ffmpeg/jsc-class-features,
~1400 turns) got stuck re-inventing what upstream already solved (e.g. private names lost on lazy re-parse of a method
body - upstream's PrivateNameEnvironment). Do NOT re-invent: PORT upstream faithfully.

## Upstream commits (downloaded to .agent/upstream/, apply in THIS order, one commit each)
  01-private-fields                 71128dbc  [JSC] Add support for private class fields (2020-06-05)
  02-static-public-fields           ed315571  [JSC] Add support for static public class fields (r269922)
  03-static-private-fields          184e8598  [JSC] Add support for static private class fields
  04-enable-private-static-fields   0ebf9170  [JSC] Enable private instance and static fields
  05-private-methods                0cf83189  [ESNext] Implement private methods (PrivateNameEnvironment)
  06-private-accessors              6f37a907  [ESNext] Implement private accessors
  07-private-static-methods         c9cb591b  [JSC] Implement private static method
  08-private-in                     e40702b9  Support Ergonomic Brand Checks proposal (`#x in obj`)
  09a-private-static-brand-fix      6c6cf859  [JSC] Private static method should define privateClassBrandIdentifier...
  09b-private-names-usedVariables   49338f8f  [JSC] Private names should be handled by usedVariables mechanism
  10-static-blocks                  c3339100  [JSC] Implement support for class static initialization blocks (2022)
Method per commit: try `git apply --3way --include='Source/JavaScriptCore/*' .agent/upstream/NN-*.diff` first (01-04 were
written against code only weeks newer than ours and may apply nearly cleanly); resolve rejects BY READING the upstream
hunk and adapting it to 610 (renamed APIs, missing helpers). If a commit needs an upstream PREREQUISITE that 610 lacks
(a helper, an IC, an option), port the minimal prerequisite and say so in the commit message. Skip only test262
config / ChangeLog / LayoutTests hunks. Commit after EACH upstream commit:
    git add <explicit paths> && git commit -m "jsc-class-upstream: port NN <upstream title> (<sha>)"
Feature flags: when a commit adds a runtime option (usePrivateClassFields, usePrivateMethods, ...), port it, and make
sure that by the end every one of these features defaults to ENABLED (04 does this for fields; do the same for later ones).
JIT tiers: port upstream's LLInt/Baseline support. Port DFG/FTL hunks if they apply cleanly; if a DFG/FTL hunk needs
large unported infrastructure, make DFG decline that opcode instead (DFGCapabilities) - correctness first.
You MAY read the old from-scratch branch for ideas (`git show ffmpeg/jsc-class-features:<path>`), but do not copy its design.

## Writable area
ONLY Source/JavaScriptCore/ (and Source/WTF/ only for a helper an upstream commit genuinely adds). Anything else -> MANUAL.

## Offline gate (from the worktree root; run in the FOREGROUND only, never with nohup/&)
Run every gate in the FOREGROUND with run_shell timeout up to 3600 s (a full x86_64 rebuild can take >30 min under
load); never nohup/& (you lose the output and start duplicate builds; build.sh refuses a 2nd build of the same dir).
    ../../../tests/offline/run-jsc-tests.sh . --upstream jsc-class         # 60 upstream stress tests, both modes
    ../../../tests/offline/run-jsc-tests.sh . --upstream jsc-class --only 05   # one commit's tests (prefix 01..10)
    ../../../tests/offline/run-jsc-tests.sh .                               # our tests 00,10,20,30,40,50 (60 = other task)
    ../../../tests/offline/run-jsc-tests.sh . --mode arm64-interp --only 20  # faster iteration
Stock 610 passes 3/60 upstream tests. Target at the end: 60/60 upstream + our 00,10,20,30,40,50 in BOTH modes
(arm64-interp and x86_64-jit; the JIT mode is where tier-up is exercised). After each commit, at least that commit's
upstream tests (--only NN) and 00 must pass in both modes before moving on. build.sh refuses a second concurrent build of
the same dir ("another build ... is already running (pid N)") - then wait for that pid. Compile errors:
`tail -50 ../../../build-jsc-host/out-jsc-class-upstream/build.log`. Do not edit tests.
Oracle: /System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc

## Report
Per upstream commit: applied cleanly / adapted (what) / prerequisites ported / hunks skipped and why; gate per commit per
mode; DFG/FTL: ported or declined per opcode; MANUAL items.
