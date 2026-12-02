FINAL REPORT

**Task:** jsc-class-upstream — port upstream WebKit's class-feature commits into JavaScriptCore 610, in order, one commit each.

**Status: COMPLETE.** Branch `ffmpeg/jsc-class-upstream` carries 11 commits (01–10, with 09 split into 09a/09b as the task file lists them). The JSC tree is clean with nothing uncommitted. Stock 610 passed 3/60 upstream stress tests; the finished tree passes **60/60 in both `arm64-interp` and `x86_64-jit`**, plus our regression tests 00, 10, 20, 30, 40, 50 (1/1 each in both modes).

## Commits (oldest → newest), all under `Source/JavaScriptCore/`

| # | Commit | Upstream | Applied / adapted / prerequisites / skipped |
|---|---|---|---|
| 01 | `db11628ad5` | 71128dbc — private instance fields | Hand-resolved BuiltinNames / LinkTimeConstant / ASTBuilder / NodeConstructors rejects: 610 lacks `HasOwnPropertyFunctionCallDotNode`; `CallFunctionCallDotNode` / `ApplyFunctionCallDotNode` pass `dot->type()`. `usePrivateClassFields` defaults true. |
| 02 | `84453211bb` | ed315571 — static public fields | Adapted the "static field named `prototype`" TypeError to 610's `emitLoad('prototype')` + `OpStricteq` (no `addStringConstant`). **Prerequisite ported:** `ParserArena::makePrivateIdentifier(VM&, ASCIILiteral, unsigned)`. `usePublicStaticClassFields` defaults true. |
| 03 | `d2017356be` | 184e8598 — static private fields | `parseClass` accepts `static #x`; new `Options::usePrivateStaticClassFields` (default **true** here; upstream left it false until their 04) forces `usePrivateClassFields` on; `$vm.isPrivateSymbol` added. No own test files upstream — verified via 01/02 suites and the oracle. |
| 04 | `3870cd7bf8` | 0ebf9170 — enable private fields | No content change (flags already true from 01/03, as the task requires); records the enablement step. test262 config / LayoutTests skipped. |
| 05 | `2e37d4ff14` | 0cf83189 — private methods (`PrivateNameEnvironment`) | `PrivateNameEnvironment` in Scope / VariableEnvironment; `op_add_private_field`, `op_put_private_field`, `op_put_private_getter/setter_by_id`, `check_private_brand`, `get_private_name`. Private names survive lazy re-parse of method bodies (the problem the earlier from-scratch branch hit). |
| 06 | `1be6f8b74d` | 6f37a907 — private accessors | `get #x()` / `set #x(v)` via 610's explicit-mode `parseFunctionInfo(..., SourceParseMode::{Getter,Setter}Mode)`; `PropertyNode::Type` → `uint16_t`; per-class GetterSetterMap installed as a private name before field initialisers; `declarePrivateGetter/Setter/Accessors`; `emitDirectGetById/PutById` (put uses 610's 4-arg `KnownDirect`). **Prerequisite ported:** `BuiltinNames` `getPrivateName` / `setPrivateName`. "private member" error wording. No DFG/FTL upstream. |
| 07 | `8e4a2e4a8a` | c9cb591b — private static methods | `privateClassBrand` added to `JSC_COMMON_PRIVATE_IDENTIFIERS_EACH_PROPERTY_NAME`; kept 610 `parseGetterSetter` / `parseFunctionInfo` signatures. Faithfully kept two upstream typos: the method branch setting `declaresStaticPrivateAccessor` (fixed by 09a) and the brand declared only under `declaresStaticPrivateMethod \|\| declaresPrivateAccessor` (never fixed upstream). |
| 08 | `65b3a74b85` | e40702b9 — `#x in obj` | `PrivateInNode`; `op_has_private_name` / `op_has_private_brand` (BytecodeList.rb, BytecodeUseDef); `operationHasPrivateName/Brand` (JSObjectInlines `hasPrivateName`/`hasPrivateBrand`, CommonSlowPaths, JITOperations); LLInt asm slow paths; Baseline `emit_has_private_name/brand`. **DFG ported in full:** `HasPrivateName` / `HasPrivateBrand` nodes (ByteCodeParser, SpeculativeJIT64/32_64, Fixup, Clobberize, DoesGC, SafeToExecute, PredictionPropagation, AbstractInterpreter). **FTL ported:** FTLCapabilities + `compileHasPrivateName/Brand` vmCall lowerings in FTLLowerDFGToB3. `usePrivateIn` defaults true. |
| 09a | `1025c1b38d` | 6c6cf859 — privateClassBrandIdentifier in class scope | One-line fix: private-method branch sets `declaresStaticPrivateMethod` (was `Accessor`). |
| 09b | `a490b6bb85` | 49338f8f — private names via usedVariables | `Scope::usePrivateName` → `useVariable`; removed `findPrivateNameScope` / `privateNameScope` / `copyUndeclaredPrivateNames*`; `popScope` returns `(UniquedStringImplPtrSet, VariableEnvironment)`; 5 node ctors + ASTBuilder/SyntaxChecker take `VariableEnvironment&&`; `declarePrivateField` out-of-line; `PrivateNameEntry` drops `IsUsed`/`IsDeclared`; `forEachUsedVariable` returns `IterationStatus`. **Skipped:** the unrelated 9-arg `createClassExpr` / `setExceptionLocation` hunk. |
| 10 | `f94e8fa33a` | c3339100 — static initialization blocks | `StaticBlockNode` wired into 610's statement factories; passes `ClassStaticBlockMode` through 610's explicit-mode `parseFunctionInfo`. **Prerequisite ported:** `Parser::m_parseMode` + `SetForScope innerParseMode`. **Skipped:** `FunctionExecutable.cpp` (610 has no `toStringSlow` / `ClassFieldInitializerMode`). **610-specific fix:** `JSFunction::callerGetter`'s exhaustive switch ended in `RELEASE_ASSERT_NOT_REACHED` → SIGTRAP on `fn.caller` in a static block; added `case ClassStaticBlockMode: return jsNull()`. |

## Feature flags — all default **true**, runtime-verified

`usePublicClassFields`, `usePrivateClassFields`, `usePublicStaticClassFields`, `usePrivateStaticClassFields`, `usePrivateMethods`, `usePrivateIn` in `runtime/OptionsList.h` (lines 509–516). Confirmed `=true` via `jsc --options` on **both** built binaries. The gate harness sets only `JSC_useJIT` / `useRegExpJIT` / `useConcurrentJIT`, so the gates exercised the real defaults. Static blocks, accessors and brand checks have no separate upstream flag.

## Gate output

```
== x86_64-jit   upstream/jsc-class: 60/60 passed   (.agent/gate-full-x86.log)
== arm64-interp  upstream/jsc-class: 60/60 passed   (.agent/gate-full-arm.log)
ours 00,10,20,30,40,50: 1/1 each in both modes
```
The x86 build was verified fresh after remedying a stale LLInt object trap (header/objects re-generated in dependency order).

## DFG / FTL

Only commit 08 carried DFG/FTL hunks; they were **ported in full**. Nothing was declined via `DFGCapabilities`.

## MANUAL items

None — every change is inside `Source/JavaScriptCore/`. (`4e4ccab63a` "cmake: libicucore.tbd" and everything below it is the supervisor's base history, not part of this task.)

## Needs supervisor verification (not exercisable here)

- **Real 10.6 browser build** (Release, x86_64): the host gate is a debug JSCOnly shell; Release-only asserts were not exercised.
- **FTL tier**: not reached by the gate's short stress tests; the FTL `HasPrivateName`/`HasPrivateBrand` lowerings are ported by reading, not runtime-tested.
- **WebCore embed path**: parser entry from the browser through the `SourceParseMode` changes was only tested via the standalone `jsc` shell.
- **Real-page smoke test** on a modern class-field/private-member-heavy bundle (e.g. GitHub) is recommended.
