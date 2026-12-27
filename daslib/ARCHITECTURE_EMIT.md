# daslib architecture notes - emission: AOT C++, standalone contexts, the text shader emitters' shared rail

Companion to `ARCHITECTURE.md` in this folder.

## shader_emit_common {#shader-emit-common}

- **One rail holds what the C-family text shader emitters read identically off the AST.**
  `shader_emit_common.das` carries each once, pure compile-time AST logic with no backend type,
  beside `shader_block_layout`, whose classification rails it reads.
- **A spelling one emitter needs alone stays in that emitter's `*_types.das`.** The rail is the
  words both emitters share; a CUDA-only or MSL-only form (CUDA's half-family test and element
  bytes, MSL's threadgroup element bytes and buffer element name) lives with the emitter that
  reads it, so a reader of the rail finds nothing that serves one backend.
- **The `[*_kernel]` annotations' companion-global scaffolding is the rail's too.** A typed
  global added at annotation time, a constant string's initializer and the never-inline pin on a
  function the kernel reaches are one procedure each (`add_typed_global`,
  `set_const_string_init`, `pin_reachable_never_inline`), which both annotations call. The stem
  those globals hang off (`kernel_global_name`: the annotation's `name =`, else the derived name
  plus the backend suffix) is read from the annotation's arguments or off the method's own
  declaration, so a lens that finds a kernel after the fact names the same globals. The CPU
  auto-inliner shares the annotation's `patch` slot while the emitter reads the tree at fixup, so
  the never-inline pin lands as a flag write, which needs no re-infer.
- **A self-method call has two forms, and the rail reads both as one (`self_call_of`).** The
  compiler hands a kernel a method call on its own self as the invoke through the instance's
  method field or - where the class family is closed, so the compiler devirtualizes the invoke -
  as the direct call of the method's function, self its first argument. An emitter resolves
  either through the kernel class's own method table, so a private kernel family emits its public
  twin's output; `spirv_emit`, which keys a call by its node, reads the direct form with its own
  `direct_self_method`.

## aot_cpp

- **`addr()` of a block local erases its type**: `preVisitExprRef2Ptr` writes
  `das_ref(__context__, <expr>)` and the address goes on as `void *`, and a block literal is
  a local of a `das_make_block<...>` type (`emitBlockLet`), whose `Block` base is not at
  offset 0 - `das_make_block_base : Block, SimNode_ClosureBlock` puts the polymorphic base
  first. So `das_ref` in `include/daScript/simulate/aot.h` returns the `Block` subobject for a
  `Block`-derived type; the C++ data walker reads that address as a `Block`. The pair moves
  together; nothing but the full `test_aot` lane fails on a mismatch.
- **A temp string site arms after the arguments**: `find_temp_string_site` (`ast_boost.das`) knows a
  site by the builtin names `_temp_string_buffered` and `_temp_string_buffered_keep`
  (`src/builtin/module_builtin_misc_types.cpp`), and `CallFunc_preVisit` writes the call inside it
  as a lambda that runs `das_temp_string_arm` (`include/daScript/simulate/aot.h`) on its evaluated
  arguments. The JIT emitter reads sites through the same function. Both pairs move together. A
  renamed builtin leaves the AOT sites unarmed: the strings go to the heap, which is correct and
  slower, and no test fails. A renamed arm function fails only the full `test_aot` build.
- **A let that moves out of a reference hands `das_move` the source itself**: `das_move`
  (`include/daScript/simulate/aot.h`) zeroes its second argument through its address, so a cast
  around the source gives it a temporary and the source keeps its value. For a `<-` initializer
  whose source is a reference (`movesOutOfReference`) the let-init emitter writes neither the string
  cast nor the constant cast. The pair moves together; `test_aot` fails on a mismatch.
- **A `finally` is a guard, and a panic skips it**: the emitter writes a `finally` as
  `das_finally([&](){...})`, and `das_final_call` in `include/daScript/simulate/aot.h` runs
  nothing when its destructor fires during an unwind
  (`include/daScript/simulate/ARCHITECTURE.md#aot-finally-unwind`). The pair moves together;
  only `test_aot` on a `DAS_ENABLE_EXCEPTIONS` build fails on a mismatch.
- **A `try`/`recover` restores the caller's fastcall depth**: the emitter writes the pair as
  `das_try_recover(__context__, [&](){...}, [&](){...})`, whose catch path puts back `fastCallDepth`
  before the recover body runs, then `abiArg`, `abiCMRES` and the stack watermark after it
  (`include/daScript/simulate/ARCHITECTURE.md#fastcall-depth-guard`). An AOT run over a capped
  program whose recursion stays interpreted exercises this restoration.
- **The exits an arm takes past its own end are scanned once for both emitters**:
  `scan_try_exits` (`try_exits.das`) raises its loop depth on `ExprFor` and `ExprWhile` alone,
  so a `break` or `continue` it reports sits at the arm's own level; `CppAot`'s `flowLevel`
  and the JIT's `emit_arm_exit` (`modules/dasLLVM/daslib/llvm_jit.das`, whose arm visitor
  starts with an empty loop stack) read the same level. The pair moves together; a mismatch
  shows only under a JIT or AOT run of `tests/language/control_flow.das`.
- **C++ identifier mangling**: `aotSuffixNameEx` prepends `_S`/`_E`/`_V`/`_f_` to a C++ keyword,
  a name with a non-alnum char, or `DELETE` (winnt.h). `buildStructEnumCollisions` forces the
  suffix on a struct and an enum of one name (one C++ namespace, two das tables) and on a name the
  C++ spells unqualified: a bound function's, handled type's or enum's C++ name, `das_`/`DAS_`/`v_`,
  and `AOT_RUNTIME_NAMES` - a pair with the `CppAot` emit strings and the headers they spell
  (`include/daScript/simulate/aot*.h`, the std ones); a new unqualified name there joins the list.
- **A struct's C++ name is built at two sites in `aot_cpp.das`**: `aotStructName`, and the inline
  `aotSuffixNameEx(info.name, "_S", ...)` in `describeCppStructInfoFields`, whose namespace comes
  from `aotModuleNameFromString`. The pair moves together; one site changed alone writes
  `offsetof`s that name a struct declared under a different name.
- **The emitter targets the MSVC/GCC/Clang intersection; the redundant-looking spellings are the
  portable ones** - `INT64_C`, the explicit `0x8000000000000000` enum arm, the `wide_bits`
  infinities and NaN of `to_cpp_float` / `to_cpp_double` (a `NAN` macro drops the sign; clang warns
  on `INFINITY` under finite math), elaborated `struct X`, double parens around `das_iterator`
  sources (most vexing parse), non-const value loop variables (`first()`/`next()` write into it).
- **Sequenced binary operands**: any op2 whose operands are not both side-effect-free is emitted as
  `das_ordered2([&](auto && __lr_left, auto && __lr_right) { return op; }, [&]() { return L; },
  [&]() { return R; })`. The function lives in `include/daScript/simulate/aot.h` and moves with the
  emitter's `__lr_left`/`__lr_right` spellings.
- **An index of a temporary matrix**, `(a * b)[1]`: `preVisitExprAt` writes
  `das_index<M>::at(<temporary>, ..)`, which gcc and clang take only by the `const` `at` (`aot.h`).
- **A `math` function gives the bits both JITs give**: the C++ name written for it
  (`SimPolicy<T>::Mad`, `vtanh`) pairs with `intrinsic_math_vecmath` (`modules/dasLLVM/daslib/`) and
  the `math` handlers of `modules/dasAsm/asm/`; only `run_tests_math_bits` fails on a mismatch.
- **Stack-frame `new`/ascend**: per-block storage declared once, the USE site
  re-initializes per evaluation (memset for `new`, whole-value overwrite for ascend) -
  dropping the reinit reuses the previous iteration's value. At scope exit the escape pass
  frees such a local by `isStackedPointee` (`src/ast/ast_escape_analysis.cpp`): a stacked
  pointee gets `builtin_collect_local(*p, size)`, which frees only the heap it owns, and a
  heap pointee gets `builtin_scope_free(p, size)`, which frees the shell too. The emitter's
  stack gate (`allocate_on_stack`; an ascend also needs `!needTypeInfo` and a non-handle type)
  must change together with that predicate; a mismatch fails only the full `test_aot` lane.
- **fp16 and the 8/16-bit lattice go through the vec4f policy ABI**: `SimPolicy_HalfVec` is
  vec4f-shaped even at width 1, so scalar fp16 always casts across the policy boundary,
  and a lattice-vector policy result must come back typed for `das_equ_val` deduction.
  Lattice swizzles use element-typed helpers - generic `das_swizzle` caps at 4 fields,
  `v_extract` is 32-bit-lane only.
- **A struct needs a COMPLETE C++ type more often than field access suggests** - globals
  need `sizeof` even untouched, and by-value field types emit depth-first before their
  owner, or the type degrades to a forward declaration.
- **A C++ type name has one speller: this emitter.** The definitions it writes and the
  cross-platform `TypeSize<...>` sizes in the type-info tables both spell through it - a
  struct info by `structInfoCppName`, any other type info by `describeCppType` over the
  `TypeDecl` that `debug_helper_find_type_decl` returns - so a definition and its debug-info
  references agree. `DebugInfoHelper` builds the RTTI data and spells no C++; the main-module
  namespace (`set_aot_main_module_name`) is emission state of the context running the emitter.
- **`fromExtraDependency` describes the host process, not the program being emitted.** The
  flag is set when the host first loaded a shared module as an extra dependency (a `-jit`
  host loads `strings`, `fio_core` and `math` that way) and stays on the shared module for
  every later compile in the process. `getRequiredModulesFor` skips such modules only on the
  regular AOT path; a standalone context decides by its linked set alone, otherwise a
  generator running under a `-jit` host (the JIT test lane) prunes the modules the program
  calls.
- **`DEFAULT_MODULE_ORDER` mirrors `register_builtin_modules_impl`** in
  `src/builtin/modules.cpp` - the same builtin C++ modules in the same order, a
  daslib-to-C++ pair `tests/aot/uncategorized_no_aot_stack_1_048_576.das` reads back from the C++ source and
  pins. A standalone context registers these first because
  module constructors `Module::require` earlier ones by name (`fio_core` takes `strings`,
  dasHV takes `rtti_core`). A module missing from the daslib list still registers, only in
  the dependencies-first pass that follows; a module added to the C++ side joins the list.
- **The AnnotationInfo table resets at the START of the debug-info dump, not its end.** The
  globals' `VarInfo`s are written after that dump and a handled global's info refers to an
  `AnnotationInfo` by the name the dump minted, so clearing on the way out would leave `&` with
  nothing after it. Only that walk reaches a global's annotation - `writeHandledAnnotations` iterates
  types, structs and functions.
- **A member pointer is qualified with `aotModuleName`, never the raw module name.** The main
  module is unnamed, so `_module.name` is empty for every type a script declares itself, while
  `describeCppType` resolves those types through `g_aot_main_module_name`. Where one emitter writes
  both - `das_safe_navigation<T, F, &T::field>` - they must agree, or the type argument names the
  context's namespace while the member pointer names nothing. Only a standalone context sets a
  main-module name, so regular AOT never sees it.
- **A wide vector by value (`isWideValue`) meets its C++ through these pairs.**
  `describeWideArgumentCppType` writes the `const T &` that `das_arg_param<T>` names, and a
  `var` argument is copied in the body (`writeWideArgument`). `ArgsConverter` reads a slot with
  `das_arg_slots<T>::get`. `returnsByAddress` pairs with `SimNode_AotCMRES::evalTo`,
  `isPassedByAddress` with `das_make_block_cmres`, the `_wide` invoke names with
  `das_invoke*_wide`, the `debug` arm with `das_debug_value`, `GetFunctionInfo` with
  `FunctionInfo::wide`. `include/daScript/simulate/ARCHITECTURE_WIDE_AOT.md#wide-aot`.

## aot_standalone

- **The entry module's structures are visited SORTED.** `visitModule` takes `sortStructures`,
  which runs `topoSortStructures` so a by-value field's structure is complete before the structure
  holding it; regular AOT passes it through `visit(program, adapter, true)` and a standalone
  context, which visits the entry module by itself, has to ask for it too. Declaration order is the
  author's, and nothing else re-derives it.
- **The context name is an identifier; the file stem is not the same string.** A stem reaches C++
  as a namespace and C as a symbol prefix, so `while.das` or `3d-math.das` would open
  `namespace while {`. `context_name` is the stem through `cpp_context_ident`, while `file_stem`
  keeps the raw name - a build system predicts the generated file names from the input path and
  cannot be told they were sanitized.
- **The generated constructor IS the init protocol** - a standalone context never calls
  `Context::runInitScript`, so the ctor reproduces its observable semantics inline:
  `memset(context.globals, 0, context.getGlobalSize())` mirrors runInitScript's globals
  memset (`src/runtime/context.cpp`), then the same-TU `__init_script(&context, true)`,
  then each `[init]` function directly. `aot_cpp.das`'s `preVisitGlobalLet` writes the
  `__init_script` signature - a daslib-to-daslib pairing nothing checks.
- **`__init_shared` is hardcoded `true`** - a fresh standalone context always owns its
  shared globals.
- **A standalone context under `solid_context` addresses every global by its offset** -
  `StandaloneContextGen` sets `fixedGlobalOffsets` from `solidContext`, and `visitExprVar` then
  writes `das_global_solid<T, stackTop>` / `das_shared_solid<T, stackTop>` in function bodies,
  the spelling `preVisitGlobalLetVariable` already uses for the initializer. The offset is a
  generation-time constant: the ctor verifies `variableLookup->valueByMnh(mnh) == offset` for
  every global. A regular AOT unit keeps `das_global<T, mnh>` in its bodies whatever the option
  says - its functions link by hash into any context, and a global's offset is that context's.
- **The ctor's base `Context(N)` folds the init headroom in, because there is no separate
  init stack** - init locals are C++ locals in AOT. A script that sets `options stack` to a
  positive value gets `N = options stack + globalInitStackSize`, honored exactly, the
  interpreter's floor included: the floor protects INTERPRETED init, while standalone init
  is AOT, so an embedded target's stack budget wins. Zero and negative fall through to
  `N = max(policies.stack, 16384) + globalInitStackSize`; `Context(0)` owns no stack, so any
  prologue would assert. The fall-through arm mirrors the interpreter's init-stack formula
  in `src/ast/ast_simulate.cpp` - a pair, deliberately divergent on the explicit-option arm.
  `globalInitStackSize` reaches the emitter through the rtti `Program` binding in
  `src/builtin/module_builtin_rtti.cpp`, so an `invoke` during init still has das stack for
  its prologue.
- **The ctor wires what the collector walks, the way `Program::simulate` does** - two pairs
  with `src/ast/ast_simulate.cpp`: `context.gcEnabled = true` is emitted for a program with
  `options gc` (simulate reads the same option into the same field), and a used global the next
  bullet keeps gets a `VarInfo __gvar_info_<index>` through the emitter's debug helper with
  `globalVariables[<index>].debugInfo` pointing at it (simulate's `makeVariableDebugInfo`);
  the collector's global walk in `src/simulate/simulate_gc.cpp` skips a global with none. The flag line is gated on
  the option because the nano context (`nano/include/daScript/simulate/simulate.h`) has no
  `gcEnabled`. `tests/aot/uncategorized_no_aot_stack_1_048_576.das` pins the emitted text; the
  watchdog (`utils/watchdog/main.das`, `options gc`, globals) is the build that compiles and
  runs it, collecting on its first tick.
- **RTTI tables are written only when `need_rtti(program)` holds** - `options rtti`, a used
  function marked `needRtti` (the RTTI-reading builtins and every caller of one), or a used `[pinvoke]` function or shared global, whose infos the
  runtime reads whatever the program calls. Otherwise no function gets one, and a global gets one
  only under a persistent heap and only if its type can hold heap data (`gcFlags`): a collect
  walks those globals and nothing else, while compiled frames push nothing for it to read.
- **There is no `!stopFlags` guard between `[init]` calls** - a panic propagates out of the
  ctor instead of soft-stopping the sequence.
- **Global init order is fixed by the program's variable index table**: `StandaloneContextGen`'s
  `preVisitGlobalLet` emits required modules' globals via ordered `for_each_module`
  before the adapter walks the entry module's own - correct only because
  `ast_allocate_stack.cpp` fills `Program::variableIndices` (read back as
  `variable_index(program, var)`) through the same dependency-first module order with the
  entry module last, and `runInitScript` executes ascending index. `[init]` function order is not re-derived at all: the emitter reads the
  simulated context's list through rtti `for_each_init_function`, so the C++ late-init
  sort stays the single source of truth.
- **The TU holds every used function of every module.** A standalone context is one
  translation unit with no other to link, so `prepareProgramForEmission`'s markers, the
  block-variable collector, `registerAotCpp`'s `ArgsConverter` thunks and
  `StandaloneContextGen` each walk the entry module through `visit_module` and then every
  foreign used function through `visit(fn, adapter)` (`foreignUsedFunctions`, aot_cpp): a
  builtin is C++ already, a template never emits, a used `[no_aot]` function was refused by
  name before the walk. A generic instance several modules instantiated has one AOT name,
  so declarations, bodies, thunks and table rows are emitted once per name. A foreign
  global's initializer temporaries collect under the collector's null key, the one
  `__init_script` declares. `UseTypeMarker` walks the foreign functions too, so an extern
  or handled type reached only from one still links its module.
- **A call into a required module is a direct C++ call.** `genStandaloneSrc` builds
  `StandaloneContextGen` with the `foreignUsedFunctions` list it then walks to emit the foreign
  bodies; the generator keeps their mangled-name hashes in `emittedForeignHashes` and answers
  `CppAot.emitsForeignBody` from them, so `isHybridCall` spells the call in the same-module
  direct form. One list feeds the table and the emission loop, so a hash in the table is a
  body in the unit; the prototype the call binds against comes from the declaration list,
  `collectProgramUsedFunctions(prog, true, false)` in `preVisitProgramBody`, a superset of that
  list deduplicated by the same `aotFuncName`. The regular `-aot` and `-lib` units answer false and keep the
  `fnByMangledName` lookup: the callee's body is in another unit. `[hybrid]` and `[jit]`
  functions keep the lookup in every unit because `isHybridCall` tests those flags before
  asking, and every Func slot (`@@fn`, class methods, finalizers) keeps it because
  `preVisitExprAddr` never asks. The dependency dump's second `CppAot` emits no expression
  and needs no table.
- **Every used `[init]` is called from the ctor, whatever module declares it.** The TU holds
  every used function of every module (above), so a required module's `[init]` has an AOT body
  like any other and needs no special case; the call order is the simulated context's own, read
  back through rtti. A `[no_aot]` one stays a collected emit error, because there is no body to
  call. An engine that registers itself from its modules - dasLLAMA's architecture registry is
  sixty `[init]` functions spread over its arch files - has no standalone form under any
  narrower rule.
- **Every used function must have an AOT body** - a standalone context has no
  interpreter, so a used `noAot` function (the `[no_aot]` annotation, or `NoAotMarker`
  finding a type AOT cannot express) is a collected emit error, never a
  `fnByMangledName` call that would crash at runtime. `prepareProgramForEmission` runs
  `NoAotMarker` first (the regular AOT paths run it too; standalone must match) and
  then `checkAllUsedFunctionsCanAot` walks used, non-builtin functions.
- **The function table is dense** - `addFunctionInfo` numbers the emitted rows in emission
  order and the ctor sizes `context.functions` by that count, not by the program's
  `totalFunctions`. The program count includes every function the interpreter simulated
  (externs among them), while the context emits only what it still reaches; a table sized
  by the larger count leaves rows of uninitialized memory that the destructor's shutdown
  walk (`runShutdownScript`) reads. Nothing reads a function by program index: AOT calls
  are direct, function pointers resolve through `fnByMangledName`, and `FillFunction`
  matches rows by AOT hash.
- **A context links the modules the program reaches, and registers the C++ ones itself.**
  `aot_cpp.das`'s `collectLinkedModules` marks the module of every used function, of every
  function a used function or global calls (`UseTypeMarker` reads the callee of each call,
  operator and `@@` address - externs carry no `used` flag of their own), and of every
  struct, enum and handled type; a program that reaches no C++ module beyond the builtin one
  links exactly that set. A nano program reaches none by contract (every builtin module is
  absent there), so its output stays registry-free.
  Once it reaches one, every linked C++ module's `module_for_each_dependency` closure joins
  the set, because module constructors `Module::require` those by name (dasHV takes
  `rtti_core` this way). A default C++ module the program never reaches stays out, however
  the compiler loaded it: a macro module's `daslib/ast` brings `rtti_core` and `ast_core`
  into the compiler, and a context that registered them would run two constructors and carry
  their code for nothing. The pruned modules (`compile time only, not linked`) get no
  `aotRequire` include and no registration.
  `standaloneModuleRegistration` orders the C++ subset and ranks it: `DEFAULT_MODULE_ORDER`
  first (the pair it mirrors is recorded in the aot_cpp section), then the rest dependencies-first, ranked
  by dependency depth. Each generated TU emits its list as a `StandaloneModule` table added to
  the process-wide list before main, and the context class takes `StandaloneModuleScope`
  (`include/daScript/simulate/standalone_modules.h`, inline so every TU shares one copy) as
  its FIRST base, ahead of `Context`: constructed before it, destroyed after it. The first
  scope constructed registers the union, rank order, and initializes once; the last scope
  destroyed shuts down - inside main, after the last context's own teardown and while the
  runtime's statics still stand. A static destructor cannot do this: it runs after main,
  when statics constructed later than it (libhv's, the runtime's own) are already gone, and
  on Windows that shutdown corrupts the heap - the exit-time race the `-exe` path avoids by
  shutting down before main returns. Two contexts with different module sets in one binary
  therefore share one lifetime. A host that registered the builtin module owns the registry
  instead: the context registers nothing and stops the program, by name, on a linked module
  the host did not register - the runtime cannot add to an initialized registry and keep
  `Initialize`/`Shutdown` balanced, and a second shutdown would walk a registry the first
  one deleted. The shutdown is `Module::ShutdownStandalone`. Handled types need the
  registry because `TypeInfo::resolveAnnotation` walks the bound environment's module
  list; a context with none dereferences a null environment.
- **Type definitions live in the header, once** - struct/enum definitions (the
  dependency dump plus the entry module's own `declarations` capture) are emitted into
  the `.das.h`, which the `.das.cpp` includes; the source never redefines them. They sit
  in module-named namespaces directly under `das`, NOT under the per-program
  `_anon_<hash>` namespace - that hash changes with the program, so it can never be a
  public name. The entry module is promoted with an empty name, which would put its
  types in an anonymous namespace (a distinct type per TU - an ODR/link break for any
  struct in an exported signature); `aot_cpp`'s `set_aot_main_module_name` names it
  after the context for the duration of standalone emission, so class signatures, the
  source TU, and the embedder all resolve the same `das::<ctx>::T`. The header carries
  `#pragma once` and the required modules' `aotRequire` includes so it stands alone in
  an embedder TU; two DIFFERENT contexts' headers sharing a das dependency still cannot
  be included in one TU (the shared types have no per-type guards).
