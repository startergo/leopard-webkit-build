# Task: jsc-class-features — backport modern class syntax into JavaScriptCore 610

## Why

The browser is WebKit 610 (Safari 14 era) on Mac OS X 10.6. Current production sites ship
bundles compiled to ES2022 class syntax that this JavaScriptCore cannot parse, and one
unparseable construct kills the whole script file:
- BBC: `SyntaxError: Unexpected token '='. Expected an opening '(' before a method's parameter list.`
  (static class fields)
- GitHub: `SyntaxError: Invalid character: '#'` (private fields / methods)
Public instance class fields already work (Options::usePublicClassFields, default true) — build on
that existing machinery.

## What to implement (in this order, each as its own commit(s), gate green before moving on)

1. **Static public class fields**: `static x = 1;`, `static [computed] = v;`, `static z;`
   Initializers run once at class definition time, in source order interleaved with other static
   elements, with `this` = the class constructor; `super.prop` works; field defined with
   [[DefineOwnProperty]] semantics (not [[Set]]).
2. **Private instance fields** `#x` (with and without initializer) and **private static fields**
   `static #x`: lexically scoped private names; `o.#x` on an object without the field throws
   TypeError (get and set); the same `#x` spelling in another class is a different name; private
   fields are not properties (invisible to Object.keys, `in` by string, Reflect.ownKeys, proxies);
   initialization order: base-class fields after super() returns, per spec.
3. **Private methods and accessors** (`#m() {}`, `get #g()`, `set #s(v)`, and static variants):
   brand semantics — calling `o.#m()` on an object lacking the brand throws TypeError; assigning to a
   private method throws TypeError; getter-only / setter-only misuse throws TypeError.
4. **Ergonomic brand checks**: `#x in obj` (fields and methods); TypeError if obj is not an object.
5. **Class static initialization blocks**: `static { ... }` — run in order with static fields,
   `this` = class, can access private static names, `await` reserved, `var` scoped to the block.

Early errors required: duplicate private names (except a getter/setter pair), `#x` referenced
outside any class declaring it, `delete this.#x`, `super()` in field initializers/static blocks,
`arguments` in initializers/static blocks.

## Design guidance (correctness first; performance is NOT a goal)

- Follow upstream WebKit's design for these features as closely as you can from your knowledge of
  JSC (lexer/parser → ASTBuilder/Nodes → BytecodeGenerator/NodesCodegen → bytecode → LLInt/JIT):
  private names as per-class lexically scoped private symbols, an instance-field initializer
  function (610 already has one for public fields), brand checks for methods.
- New bytecodes are welcome. To keep the JIT surface small:
  - LLInt: implement them via slow paths (CommonSlowPaths / LLIntSlowPaths) like other rarely-hot ops.
  - Baseline JIT: implement each new op as a slow-path call (the JITSlowPathCall pattern used by
    other ops), no inline fast path required.
  - DFG/FTL: you may mark code blocks containing the new ops as not compilable
    (DFGCapabilities: CannotCompile) so they stay in Baseline — that is acceptable for this port.
    If you do implement DFG/FTL support, it must pass the x86_64-jit gate mode.
- Do not change behaviour of existing features. Do not touch the WebCore/WebKitLegacy layers.
- Keep everything compiling with the current tree's C++ standard and with both host (arm64) and
  the 10.6 x86_64 browser build (no newer-macOS APIs; this is pure JSC code, so normally a non-issue).

## Writable area

ONLY `Source/JavaScriptCore/` (parser/, bytecompiler/, bytecode/, llint/, jit/, dfg/, ftl/, runtime/,
builtins/, interpreter/, generator scripts under Source/JavaScriptCore/). If generated-bytecode lists
(BytecodeList.rb etc.) need updating, they are inside this area. Anything outside → MANUAL item.

## Offline gate (you CAN and MUST run this)

From your worktree root:

    ../../../tests/offline/run-jsc-tests.sh .

It builds host JavaScriptCore shells from YOUR worktree (incremental; the first build takes a few
minutes per architecture, later ones are fast) and runs `tests/offline/jsc/*.js` in two modes:
- arm64-interp: native, interpreter only (LLInt + Yarr interpreter)
- x86_64-jit: x86_64 under Rosetta with Baseline/DFG/FTL ON; the tests' hot loops force tier-up.
A test passes only if it passes in both modes. Useful while iterating:

    ../../../tests/offline/run-jsc-tests.sh . --only 10          # just static fields, both modes
    ../../../tests/offline/run-jsc-tests.sh . --mode arm64-interp --only 20
    tail -50 ../../../build-jsc-host/out-jsc-class-features/build.log   # compile errors

Read the tests (outside your worktree: `cat ../../../tests/offline/jsc/<file>`); do not edit them.
Your target: 00-baseline, 10-static-fields, 20-private-fields, 30-private-methods, 40-private-in,
50-static-blocks all PASS in both modes. 60-regexp-lookbehind belongs to a different task (it will
keep failing on your branch — that is expected). The baseline must never regress.

You can also run ad-hoc snippets with the shell you built, e.g.
    DYLD_FRAMEWORK_PATH=../../../build-jsc-host/out-jsc-class-features/lib JSC_useJIT=false \
      ../../../build-jsc-host/out-jsc-class-features/bin/jsc -e 'class A { static #x = 1; static g(){ return A.#x } } print(A.g())'

## Report

Per feature: design (parser, AST, bytecode, runtime), the new/changed opcodes and how each tier
handles them (LLInt / Baseline / DFG-FTL support or CannotCompile), the early errors implemented,
the gate output pasted (both modes), anything not covered by the tests, and what the supervisor
should check in the real browser (BBC/GitHub bundles).
