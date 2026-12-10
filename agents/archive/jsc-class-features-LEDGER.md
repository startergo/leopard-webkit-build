# LEDGER — jsc-class-features (JSC 610: static fields, private names, #x in, static blocks)

## Goal
Backport ES2022 class features into JSC 610 (branch ffmpeg/jsc-class-features). Gate
`../../../tests/offline/run-jsc-tests.sh .` must PASS 00,10,20,30,40,50 in BOTH modes (arm64-interp,
x86_64-jit). 60-regexp-lookbehind = other task (FAIL ok). ANOTHER AGENT builds on this host (load varies).
Work ONLY in Source/JavaScriptCore/. Final reply = report (no tool call).

## Tooling rules (hard-won)
SUPERVISOR RULE: run the gate in the FOREGROUND only (run_shell timeout up to 1800), NEVER nohup/& (duplicates
killed the build dir). build.sh refuses a 2nd concurrent build of same dir -> wait for that pid instead.
run_shell REFUSES commands containing build-tool words (n*a-nja, cm*e) even in grep patterns, and `cd`
outside the worktree. No `timeout` binary. `git status --short` TIMES OUT -> `git diff --stat`. STALE git LOCK:
rm -f "$(git rev-parse --git-dir)/index.lock" before commit.
GATE: `../../../tests/offline/run-jsc-tests.sh . [--only PAT] [--no-build] [--mode M]` run in the FOREGROUND
(run_shell timeout 1800; pipe through `grep -av "^\[" | tail -25`; a cold build ~10+ min/arch, incremental
~3-5 min). If "another build ... is already running (pid N)" -> wait for N.
arm64 OUT=out-jsc-class-features; x86_64 OUT=out-jsc-class-features-x86_64 (Rosetta, SLOW). PASS iff
"PASS <basename>" in output. Build errors: grep -a "error:" $OUT/build.log (log is binary -> -a).
Ad-hoc: J=$PWD/../../../build-jsc-host/out-jsc-class-features; DYLD_FRAMEWORK_PATH=$J/lib JSC_useJIT=false $J/bin/jsc FILE.
TOOL OUTPUT IS TRUNCATED: always re-read source regions before editing. Tests: `cat ../../../tests/offline/jsc/<n>.js`.
Parser.cpp facts: `propertyNames` is NOT a member -> use `const CommonIdentifiers& propertyNames = *m_vm.propertyNames;` local.
`currentScope()` returns ScopeRef (only operator->, index(), containingScope()); ScopeRef::operator->() RETURNS Scope* rvalue
-> `Scope* s = currentScope().operator->();` (no &). createSavePoint(context)/restoreSavePoint(context, savePoint) both take context.
Parser has NO parse-mode member (mode only passed to parse()/parseInner).

## Done
- COMMITTED 10cd513d46 (23 files, ~1000 lines): Lexer PRIVATENAME token; parser: ClassStaticBlockMode,
  private fields/methods/accessors (parseClassProperty), static #x, this.#x/super.#x/o.#x, `#x in o`,
  SyntaxChecker, early errors. Bytecode ops: op_new_private_symbol, op_get_private_name, op_put_private_name,
  op_define_private_field, op_private_in (BytecodeList.rb, LLInt asm slowPathOp, JIT.cpp DEFINE_SLOW_OP,
  DFGCapabilities CannotCompile, CommonSlowPaths, BytecodeUseDef).
  NodesCodegen.cpp helpers: emitBindPrivateName(name,symbol), emitLoadPrivateName(dst,Identifier),
  emitCreatePrivateSymbols(list), emitLoadComputedFieldName, emitPutPrivateMethodOrAccessor, emitStaticClassField.
  PropertyListNode::emitBytecode(generator, dstOrConstructor, prototype, instanceFieldLocations) + 2-arg
  "install mode" (m_isInstancePrivateInstall: private instance methods/accessors installed on `this` by the
  class field initializer function: getter/setter -> emitPutGetter/SetterByVal(this,sym), else CallDefineProperty).
  ClassExprNode::emitBytecode: emitDefineClassElements; emitNewInstanceFieldInitializerFunction(..., m_classHeritage).
- UNCOMMITTED Parser.cpp parseInstanceFieldInitializerSourceElements (:3133-3280) + Parser.h Scope::declarePrivateName/
  hasPrivateName/undeclarePrivateName + VariableEnvironment.h IsPrivateName=1<<10, IsPrivateGetter=1<<11, IsPrivateSetter=1<<12.
  parseInstanceFieldInitializerSourceElements re-parses recorded instanceFieldLocations into the initializer fn body:
  fields -> createDefineField; `get #g`/`set #s` -> undeclare, parseGetterSetter wrapped in createExprStatement(
  createPropertyList) [install mode]; `#m(` -> MethodMode fn + createMethodDefinition + createProperty(PrivateName) in expr stmt.
  Pre-pass declares private names (plain) found at the locations in the stand-in class scope, collected in
  Vector<const Identifier*> prePassDeclaredNames; at END undeclared again so fn body env has no "#x" slot; codegen
  resolves via op_resolve_scope by name into the class LexicalEnvironment. COMPILES.

## Gate status
arm64-interp --only 20 (foreground, post-fix): BUILD OK; 20-private-fields FAIL:
  `SyntaxError: Unexpected token '#count'. Private field '#count' must be declared in an enclosing class.` at line 5.
00 baseline not re-run since the last commit.

## Current focus
BUG CONFIRMED (jsc snippets, JSC_useJIT=false): outer syntax pass OK ("parsed ok" printed), failure happens at
LAZY RE-PARSE of the method body when first compiled:
  `class A { static #c = 0; static g(){ return A.#c } }` + A.g()  -> SyntaxError "#c must be declared"
  `class A { static #c; g(){ return A.#c } }`  OK ;  `#c = 0; constructor(){ this.#c }` OK (ctor eager? no: works).
  Hmm "constructor(){ A.#c++ }" with `static #c = 0` works -> constructor is NOT re-parsed lazily (or is?). TBD.
MECHANISM: Parser::parseInner (Parser.cpp:212) on re-parse (m_lexer->isReparsingFunction()) pushes ONLY the
  function's own scope; the class scope (with private names) is gone -> usePrivateName (Parser.h:1278, walks
  m_scopeStack for isClassScope()&&hasPrivateName) fails. 610 handles `super` via FunctionNode superBinding/
  constructorKind stored in metadata (createFunctionMetadata at :2128/:2147) and public fields via
  instanceFieldLocations (emitNewInstanceFieldInitializerFunction BytecodeGenerator.cpp:3081, setInstanceFieldLocations).
NEXT (design): carry the class's private names to the re-parse. Options:
  (a) FunctionMetadataNode/FunctionNode gets `Vector<RefPtr<UniquedStringImpl>> m_privateNames` (set in
      createFunctionMetadata/createAssignResolveAST from the enclosing class scope's private names) and
      BytecodeGenerator's reparse path passes them to Parser::parse(...) -> parseInner declares them in a
      stand-in class scope before parsing the body (like instanceFieldLocations param). Must find where
      reparse is launched (grep "setIsReparsingFunction" in bytecompiler/ or runtime/) and how the FunctionNode
      is reachable there (SourceCode + UnlinkedFunctionExecutable::parameters? ...).
  (b) fallback: force eager parse of method bodies when the class has private names (check what decides
      lazy vs eager: SyntaxChecker vs ASTBuilder in parseSourceElements -> parseStatement w/ "m_parserState....").
Check also generators/async methods (reparse of body with different parse modes) & arrow fns inside methods (nested).

## Dead ends
- `--no-run` not a gate option. PropertyNode has no position() beyond m_position. failIfFalse doesn't return in value-returning fns.
  New ops lack metadata -> RETURN()/END(). `--dumpBytecode=/path` NOT a jsc option; env JSC_dumpGeneratedBytecodes=true.
  Installing private instance methods on the prototype = WRONG (brand per instance).
  Object-literal PropertyListNode::emitBytecode(generator,dst) can't be reused as-is: `dst` (often null) is the target.
  Pre-pass declaring accessor names with getter|setter flags -> parseGetterSetter dup check fires. FIXED by plain declare + undeclare.
- `&currentScope().operator->()` -> compile error (operator-> returns Scope* rvalue). Use `currentScope().operator->()`.
- nohup/& gate runs: FORBIDDEN by supervisor (ran two builds at once on the same dir).

## Next steps
1. Implement private-name propagation into lazy re-parse (option a or b above). Test 20 + /tmp/p2.js p3.js; commit.
2. Gate `--mode arm64-interp` all 10..50, fix, commit per feature. Then x86_64-jit gate (slow); verify DFG declines new ops.
3. Full both-mode gate, final report (design per feature, opcodes + tiers, early errors, gate output, MANUAL items, browser checks).
