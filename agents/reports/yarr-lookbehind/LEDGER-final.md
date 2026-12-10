# LEDGER — yarr-lookbehind (session 3, resumed; PHASE: backport upstream fixes; ~300 turns used)

## Goal
ES2018 lookbehind (?<= ) / (?<! ) in Yarr 610 (parser, interpreter backward matching, JIT refusal) — DONE & committed.
CURRENT PHASE (supervisor msg): backport upstream lookbehind fixes from .agent/upstream/*.diff (ADAPT by hand, never git apply;
they are against a 2022-24 tree using `ByteTerm::m_matchDirection` + `term.subpatternId()`/`atom.ids` instead of our TypeBackward*/atom.subpatternId,
and `m_compileMode == JITCompileMode::IncludeSubpatterns` instead of our `compileMode == IncludeSubpatterns`):
01 = upstream lookbehind impl (reference only), 02 = lookaround capture clear (cbde560a / 249330; interp + YarrJIT; lifts "do not touch capture reset"),
03 = greedy backref backtrack (c654724c) — covered by our hang fix, 04 = charclass backtrack (258531), 05 = check amount (273254).
Gate: `../../../tests/offline/run-jsc-tests.sh . --only 60`, `--only 00`, and `--upstream yarr-lookbehind` (3 upstream stress tests, both modes). Target: all pass. Then final report.

## Done (COMMITTED 4 commits on ffmpeg/yarr-lookbehind)
- 2f047c9dad parser; 1c6518f355 interpreter (TypeBackward* terms, emitDisjunction(.., backward) reverses order);
  89a77fe431 JIT bail (JITFailureReason::LookbehindAssertion);
  c898fdbb76 hang fix in backtrackBackwardBackReference (YarrInterpreter.cpp): guard on offsetNoMatch/empty capture → setPos(begin), false;
  greedy: `if (matchAmount) {--matchAmount; uncheckInputBackward(consumed/(matchAmount+1)); return true;}`; non-greedy tries one more rep else setPos(begin.

## IN PROGRESS — Upstream 02 port (UNCOMMITTED; files Source/JavaScriptCore/yarr/{YarrInterpreter.cpp,h,YarrPattern.cpp,h,YarrJIT.cpp}) — arm64 VERIFIED OK
- YarrInterpreter.h: `atom.subpatternId` → `atom.ids.subpatternId` (24 sites); union `struct { unsigned subpatternId; unsigned lastSubpatternId; } ids;`;
  ctors set `atom.ids.lastSubpatternId = 0;`; methods `containsAnyCaptures()`, `subpatternId()`, `lastSubpatternId()` after `invert()`.
- YarrInterpreter.cpp: backtrackParentheticalAssertionBegin invert path clears output[subpattern<<1]=offsetNoMatch for subpatternId..lastSubpatternId (lines ~1490);
  backtrackParentheticalAssertionEnd same clear before `term -= width; return false` (~1528); atomParentheticalAssertionEnd gains `unsigned lastSubpatternId` param.
  FIXED: atomParentheticalAssertionEnd used to write terms[endTerm] before appending (OOB → SIGTRAP). Now: append first, then set width/lastSubpatternId.
- YarrPattern.h: PatternAlternative ctor `(PatternDisjunction*, unsigned firstSubpatternId = 1)`; m_firstSubpatternId/m_lastSubpatternId; `addNewAlternative(unsigned firstSubpatternId)`;
  helpers `needToCleanupCaptures()`/`firstCleanupSubpatternId()`.
- YarrPattern.cpp: atomParenthesesSubpatternBegin & atomParentheticalAssertionBegin → `addNewAlternative(m_pattern.m_numSubpatterns)`; copyDisjunction copies ids;
  disjunction() sets `m_lastSubpatternId = m_pattern.m_numSubpatterns` when parent->m_parent is null (i.e. alternative CLOSED).
- YarrJIT.cpp: OpBodyAlternativeNext clears matches of prior alternative if needToCleanupCaptures() (~2327); backtracking OpParentheticalAssertionBegin invert path clears matches (~3375) then jump(endOp.m_reentry).
- VERIFIED arm64-interp (build 13:54, after ordering fix): gate 60 PASS, 00 PASS. /tmp/cap02.js: A1-A4, L1-L11, Q1-Q5 all spec-correct.

## Gate status
- arm64-interp: 60 PASS, 00 PASS (current tree). x86_64-jit: REBUILD IN PROGRESS, launched detached (nohup ... & disown; `setsid` does NOT exist on macOS):
  `nohup ../../../tests/offline/run-jsc-tests.sh . --only 60 --mode x86_64-jit > /tmp/gate60x86.log 2>&1 < /dev/null & disown`
  Poll: `tail -5 /tmp/gate60x86.log; tail -2 ../../../build-jsc-host/out-yarr-lookbehind-x86_64/build.log | cut -c1-150`. OK when `Linking CXX executable bin/jsc`, no `error:`.
  Full x86_64 rebuild (header change) >30 min (tool timeout) → ALWAYS launch detached. build.sh auto-removes stale locks.
- x86_64 shell REQUIRES DYLD_FRAMEWORK_PATH=$OUT/lib (else SIGBUS). Interp env: JSC_useJIT=false JSC_useRegExpJIT=false.

## BUG HUNT (interp, /tmp/v0405.js, arm64 build 13:54) — only X1 and X18 are REAL failures
- MY EXPECTATION ERRORS (engine is right): X6 "abe" can't end in a_d → null OK; X10 "foo bar": 'bar' at 4 preceded by "oo " → null OK;
  X20 wrong input; X27 `(?<=(a|b)*?)c` lazy → 0 reps → capture undefined is SPEC (lazy tries fewest first from the lookbehind end); T21b/d/X14/X21/X22 = JSON escaping / `undef` quoting in my harness.
- X1  `/(?<=ab|c)def|cdef/` on "abcdef" → got ["cdef"], expected ["def"].   ← REAL (alt with different min length in lookbehind)
- X18 `/(?<=(a|bc)(d|efg))h/` on "bcdefgh" → got null, expected ["h","bc","efg"]. ← REAL (two groups each with different-min alternatives)
- Bytecode dump (JSC option `--dumpCompiledRegExpPatterns=1`, dumps PatternAlternative tree BEFORE ByteTerm lowering, so shows pattern inputPositions only):
  X1 lookbehind body: alternative#0 'a'@0 'b'@1 ; alternative#1 'c'@0 — then 'd'@0 'e'@1 'f'@2 in the outer alt. Pattern tree looks right.
  Suspect: in backward mode `emitBackwardTerm` passes inputPosition 0 for everything (OK) BUT the ByteTerm 'alternative.next/.end' offsets & closeAlternative frame handling for the nested alternatives inside the lookbehind body, or
  `matchDisjunction` TypeAlternativeDisjunction/TypeAlternativeEnd path (lines ~1831 and ~2088) uses `backTrack->offset` from frame[frameLocation] — frameLocation of the AlternativeBegin is `m_pattern.m_body->...`? For nested alternative lists inside lookbehind, the frame slot may collide with the lookbehind assertion's own backtrack info (YarrStackSpaceForBackTrackInfoParentheticalAssertion) or the alternatives' frame locations overlap (frame location 2 in X1 dump; callframe size 6).
  NEXT: dump ByteTerms (not just PatternAlternatives) — write a tiny debug loop? NO: instead reason with the frame locations: X1: lookbehind frame 0, alt list frame 2, outer callframe 6. TypeAlternativeBegin stores backTrack->offset in frame[2]; lookbehind ParentheticalAssertionBegin stores BackTrackInfoParentheticalAssertion at frame[0] (2 slots?) → no overlap. Hmm.
  Alternative idea: X1 "abcdef": body alt#0 'b','a' backwards from pos 3 → pos 3 is 'd'?? NO: 'def' at 3; lookbehind at pos 3 reads chars 2,1 = 'c','b' → 'b' ok, 'a' vs 'b' fail → backtrack → alt#1 'c' at char 2 → ok → lookbehind succeeds → "def". Got "cdef" → means alt#0 matched or alt#1 failed & body restarted at pos 4 ('cdef' alt#1 of OUTER). So alt#1 'c' likely FAILED. In backward mode alt#1 'c' checkInput offset: alternativeBodyDisjunction/alternativeDisjunction emitted between alternatives — in backward branch we `continue` WITHOUT emitting `alternativeDisjunction()`? NO — it IS emitted before the `if (backward)` block (alt>0). OK.
  REAL SUSPECT: `closeAlternative`: `if (!terms[beginTerm].alternative.next) remove(beginTerm)` — fine. The TypeAlternativeDisjunction backtrack path: `offset = alternative.next; term += offset; if (offset>0) MATCH_NEXT; BACKTRACK` → when alt#0 fails, term += next → lands on alt#1's first term? `alternative.next` is the fwd distance to the NEXT disjunction term (it's set at emission as 1?) — check `alternativeDisjunction()`/`closeAlternative` arithmetic: closeAlternative sets `.end` on each disjunction and `.next` of LAST = origBegin - begin (negative). Backtracking from alt#0's 'b' failure goes to previous term = TypeAlternativeDisjunction? No: 'b' fails → BACKTRACK → --term → 'a' (PatternCharacterOnce, no backtrack → BACKTRACK) → --term → TypeAlternativeBegin? In the sub-disjunction (lookbehind body) terms are [SubpatternBegin? no — ParentheticalAssertion body disjunction] = [AlternativeBegin, 'b','a', AlternativeDisjunction, 'c', AlternativeEnd] + assertion begin/end wrappers. 'a' fails backtrack → --term → AlternativeBegin → backtrack case TypeAlternativeBegin: `offset = alternative.next; term += offset` → next for AlternativeBegin is distance to AlternativeDisjunction (=3) → term → AlternativeDisjunction → MATCH_NEXT → 'c'. That works IF alternative.next was set on the AlternativeBegin. Check `alternativeDisjunction()` emission: it appends ByteTerm::AlternativeDisjunction with `.next` placeholder; closeAlternative fixes `.end`/`.next`. Likely fine.
  So why does 'c' fail? checkInput/positiveInputOffset: emitBackwardTerm uses inputPosition 0 → `atomPatternCharacter(ch, 0, ...)`; the backward matcher for PatternCharacterOnce with inputPosition 0 reads `input.readChecked(inputPosition)`? For BACKWARD Once/Fixed the match case must `uncheckInput` FIRST then read at 0, or read at -1. In X18 group 2 'd' has inputPosition 1 → in backward mode we pass 0 (correct since the group's terms are matched from the group's END position) — so inputPosition must be handled inside the backward term (consume-then-check). Verify matchBackwardPatternCharacter / TypeBackwardPatternCharacterOnce code path: which cases in matchDisjunction handle TypeBackward*? grep 'TypeBackwardPatternCharacter' in matchDisjunction.
  Hypothesis B (X1): the lookbehind body's alternatives are emitted into the SAME ByteDisjunction as the outer alternative (lookbehind body terms are sunk into a ByteDisjunction by atomParentheticalAssertionEnd). After sinking, the AlternativeBegin/Disjunction/End offsets (relative indices) remain valid since the whole block moves together. OK.
  Hypothesis C: onceThrough/BodyAlternativeNext irrelevant (lookbehind body uses plain AlternativeBegin).
  NEXT CONCRETE STEP: test `/((?:ab|c))def/` forward (works?) and `/(?<=ab|c)d/` on "abd" vs "cd"; `/(?<=a|bc)x/`, `/(?<=ab|cd)x/` (equal min sizes) to isolate "different min sizes" vs "any alternation in lookbehind".

## Upstream 04 / 05 analysis
- 04 (charclass backtrack, unicode): our matchBackwardCharacterClass/backtrack already in post-04 shape (give back exactly one codepoint). T21a,c,e PASS. SKIP code change.
- 05 (check amount): upstream emitParentheticalAssertion Backward branch: `minAlreadyChecked = min(disjunction->m_minimumSize, parenthesesInputCountAlreadyChecked)`;
  if minimumSize > minAlreadyChecked: countToCheck = minimumSize - minAlreadyChecked; haveCheckedInput(countToCheck + currentCountAlreadyChecked);
  backwardUncheckAmount = (minimumSize > disjunction->m_minimumSize) ? countToCheck : minimumSize; final `uncheckInput(backwardUncheckAmount)` only if nonzero.
  OUR emitParentheticalAssertion is a different shape (written for 610). T101 PASSES already.

## Ad hoc / tools
- Interp run: DYLD_FRAMEWORK_PATH=../../../build-jsc-host/out-yarr-lookbehind/lib JSC_useJIT=false JSC_useRegExpJIT=false ../../../build-jsc-host/out-yarr-lookbehind/bin/jsc /tmp/x.js
  Add `--dumpCompiledRegExpPatterns=1` to dump the compiled pattern tree (dumpDisjunction, YarrInterpreter.cpp ~2889).
- x86 JIT shell: ../../../build-jsc-host/out-yarr-lookbehind-x86_64/{bin,lib} (DYLD_FRAMEWORK_PATH=$OUT/lib mandatory).
- No oracle jsc on this host → compare against spec expectations by hand (careful: JSON.stringify escapes non-BMP as \uXXXX surrogate pairs; String(undefined)="undefined").
- /tmp test files: v0405.js (04/05 + X1..X31 vectors), cap02.js (capture clear), bb.js, lb*.js, lb1.js, b4.js, hang.js, final-check.js, oracle.js, lb_regress*.js, dump1.js.
- Compile errors: `grep -n 'error:' ../../../build-jsc-host/out-yarr-lookbehind*/build.log`.
- GOTCHAS: never paste truncated shell output into a file; re-read source before and after each replace. `cd /tmp` / `cd ..` are REFUSED — use absolute /tmp paths, $OUT var.
  shell output is TRUNCATED. Another agent's ninja (out-yarr-class-features) may run concurrently — don't kill it. Gate runs >30 min must be launched detached.

## Dead ends
- Hand traces of hang failed; fix = `consumed` + offsetNoMatch/empty guard (DONE, committed).
- Do not touch forward-capture semantics except via 02 backport (supervisor lifted for 02 only).
- interpret() inits only output[i<<1] — not my bug.
- Changing Parser delegate `disjunction()` signature → touches WebCore URLFilterParser.cpp (outside writable area) → use parent->m_parent check instead.
- B4 per-evaluation lookbehind capture reset + YARR_TRACE scaffolding: dropped (superseded by 02 / debug-only).
- Running ninja directly is blocked by rules (only gate script builds). Foreground gate for a full x86 rebuild → tool TIMEOUT kills the build. `setsid` missing on macOS.

## Next steps
1. Isolate X1/X18 with minimal patterns (`/(?<=ab|c)d/` on "abd"/"cd", `/(?<=a|bc)x/`, equal-min alternation) then read the TypeBackward* match/backtrack cases in matchDisjunction + alternativeDisjunction/closeAlternative offsets; fix in YarrInterpreter.cpp.
2. Re-run /tmp/v0405.js + /tmp/cap02.js + gate 60/00 (arm64 --mode arm64-interp foreground OK for .cpp-only changes, few min).
3. Poll x86 build (`tail /tmp/gate60x86.log`); after new fixes rebuild x86 too (detached). Commit 02 (+ fixes) staged by explicit path. `--upstream yarr-lookbehind` both modes. Final report.
