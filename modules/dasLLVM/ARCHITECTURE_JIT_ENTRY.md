# dasLLVM Architecture - the JIT entry and the cache hit

Companion of `ARCHITECTURE.md` (its jit backend pipeline section routes here). Contract: `ARCHITECTURE_COMMON.md` (repo
root). This document carries how a program reaches the JIT, what a DLL cache hit costs, what the
keys fold beyond the AOT hashes, and how a build's files are published.

## Three modules where there was one

`daslib/just_in_time.das` - the module the host injects under `-jit` - requires
`llvm_jit_link.das` and nothing of the emitter. The driver is split by what a cache hit needs:

- `llvm_jit_plan.das` holds everything `run_jit` decides before it touches LLVM: the resolved
  options (`JitPlan`, `make_jit_plan`), the candidate set, the DLL key (`jit_dll_basename`,
  `jit_env_salt`, `LLVM_JIT_CODEGEN_VERSION`), the DLL probe (`probe_dll`, `get_dll_missing`),
  the extern-slot resolution (`DllExternResolver`, `resolve_dll_externs`) and the sim-node
  install (`install_dll_functions`). Its one use of the LLVM bindings is the three host
  queries the key folds - default triple, host CPU name, host CPU features.
- `llvm_jit_link.das` is the entry: the `jit_llvm` simulate macro, `run_jit_linked`, and the
  `[finalize(late), no_jit]` finalizer that frees the jit state when the last sharing context
  goes.
- `llvm_macro.das` is the emitter's macro context, reached only by name: `run_jit_codegen`
  wraps `run_jit` (`llvm_jit_run.das`). Nothing requires it from a program. An in-memory engine
  is disposed by `free_jit_engine` of the `jit` module, so a context that outlives the emitter
  still frees it.

`run_jit_linked` computes the plan, and when the plan is a content-addressed or pinned DLL with
candidates it opens the DLL and probes it. A hit binds in place: `mark_jit_selection` makes the
program's jit selection (`Program::jitSelected`) the functions the DLL holds, `resolve_dll_externs` fills
the DLL's extern slots, `install_dll_functions` points the sim nodes at the DLL's code, and
`set_jit_state` records the handle. Everything else - a miss, an exe, a wasm, an AOT object,
compile-only, an in-memory run, a static host - goes to the emitter:
`macro_context_of("llvm/daslib/llvm_macro")` (`daslib/cross_context`) brings the module in
through `require_module_now` on the first call and answers the context it already has after,
and `invoke_in_context` runs `run_jit_codegen` there with the program and context pointers. The
emitter recomputes the same plan - its inputs are the program and the command line - and takes
the pipeline `ARCHITECTURE.md`'s "The jit backend pipeline" describes; on a warm run the emitter's ~40 modules are never
read from the module cache and its macro contexts never simulated, which is the whole of the
saving. The emitter's load is JIT work and prints its own `LLVM JIT time: emitter load` line; its modules
are records of a module cache of their own, keyed without the script
(`src/ast/ARCHITECTURE.md#require-after-walk`): the first miss under a set of host flags writes
them, and every script run under those flags reads them.

## The key folds the candidate set

`jit_dll_basename` folds the AOT hashes of the CANDIDATES - every function the context holds
that the policy selects, `[no_jit]` aside - not of the functions the emitter finally emits.
The emitter's content gate (`DisableJitVisitor`) drops candidates it cannot lower, but the
gate is a function of the candidates, the emitter version and the target, all of which the
key folds, so one key still names one DLL. What the hit path gains is that it never runs the
gate: `probe_dll` binds a candidate the DLL holds under a matching hash, leaves one the DLL
lacks to the interpreter (the gate dropped it at codegen), and calls a candidate held under
another hash, or a `[no_jit]` function the DLL holds, a miss. A DLL that binds nothing is a
miss too: a pinned `-output` path is one name for every program pointed at it, and a DLL
another program wrote holds none of this one's functions. A program with no candidates never
loads the emitter - the link module logs the interpreted run and returns. An extern slot the
process cannot fill on a hit - a builtin with no interop address here, a handled type's helper
from a module this process lacks, process facts the key does not fold - is logged and handed to
the emitter, whose content gate decides again and rewrites the DLL, where a panic would repeat
on every run against the same name. `LLVM_JIT_CODEGEN_VERSION` 0x7d is the key's change of
shape.

The candidate set reads the CONTEXT, not the `used` flag alone: `get_function_by_mangled_name_hash`
answers whether the simulated program holds the function. A module compiled into the process
after this program simulated - the emitter a late require brings in - runs its own symbol-use
passes over the shared modules it requires, and what they compute lives on its own `Program`
(`src/ast/ARCHITECTURE.md#program-scoped-symbol-state`), so this program's answers stand; the context check is the
second line, for the window inside one plan.

## The extern resolver needs no intrinsic table

`DllExternResolver` walks each bound function and fills the DLL's extern slots: the interop
address of every builtin called, the interpreter address of every callee the DLL does not hold
(not in the program's jit selection), the handled-type and table helpers. The emitter's resolver used to consult
`has_intrinsic` to skip calls it had lowered inline; the DLL already knows - a lowered call has no
slot - so the resolver asks `set_glob_address`, which returns false for a slot the DLL lacks, and
only a slot the DLL holds and nothing can fill is an error. The emitter and the hit path share the
one resolver, and the visitor's borrowed fields (`dll`, `jit_context`, `uid`) carry
`@do_not_delete` because the resolver is deleted after the walk and its objects live on.

## What stays out of the program's jitted set {#jit-set-exclusions}

The finalizer is program code, so everything it reaches joins the program's used set and is a JIT
candidate in every jitted program. `free_jit_context` is one function - a jitted program carries
it and nothing else of the link module - `[no_jit]`, calling externs only (`get_module`,
`find_macro_context`, `invoke_in_context`); a das
helper on that path - `macro_context_of`, say - would put `daslib/cross_context`'s functions,
blocks passed to C++ with a `LineInfoArg`, into every program's DLL, and the emitter cannot lower
those. `llvm_exe.das`'s standalone-exe sweep skips `llvm_jit_link` the way it skips `llvm_macro`:
an exe has no jit state to free, and the strict sweep refuses a `[no_jit]` function otherwise.
A batch of programs in one process (dastest) exercises both: a program that fails inside the
emitter must drain the codegen accumulators (`reset_codegen_accumulators`) on its way out, or the
next program's fileinfo ctor asserts on names that belonged to the last one.

## The hint folds key what the AOT hash cannot see {#hint-folds}

A function's AOT hash walks what simulation reads, so an input only the backend reads is invisible
to it: loop-hint annotation arguments, `[llvm_code]` generator arguments, `[hint(...)]` arguments
(they become LLVM function attributes - `alwaysinline`, `noalias=`, `optnone`) and
`[never_fast_math]` (`ARCHITECTURE_FAST_MATH.md#never-fast-math`). None of them has a SimNode, so
changing one alone leaves the AOT hash identical, and the cache would serve the old code back.
`fold_loop_hints`, `fold_llvm_code_hints` and `fold_function_hints` (`daslib/llvm_jit_plan.das`)
fold them per function, and `fold_jit_only_inputs` chains them with the extern slot names
(`ARCHITECTURE_CODEGEN_IDENTITY.md#extern-slot-names-key`): it is the one fold both cache keys
take - the DLL key and each split partition's key - beside the AOT hashes, so an input added to it
reaches both. `fold_function_hints` folds each annotation after its function's mangled name:
the key is a sequence of tokens, so without the name a marker moved from one function to another
folds to the same key and a warm cache serves code where the wrong function carries it.
`fold_loop_hints` folds one token per loop ahead of that loop's hints, for the same reason: the
token keeps each loop's place in the sequence, so a hint moved to another loop, in the same
function or in another one, changes the key.
`fold_strict_aliasing_exclusions` folds the typed model's verdict the same way, after the name of
each function it untags (`ARCHITECTURE.md#pointer-alias-model`): the verdict is computed over the
whole candidate set in `make_jit_plan`, before either key, and a body in one partition can flip a
function's verdict in another, so a partition key without it would serve a tagged object back.

## An artifact is published by rename {#artifact-publish}

Codegen writes each artifact under a temporary name and publishes it by renaming it to its final
name: `publish_object` (`daslib/llvm_jit_run.das`) moves one file, `publish_link_set` every file
the DLL link produced. Rename replaces an existing writable file on both Windows and POSIX.
If rename fails and a final still exists, the temporary is discarded without logging.
A content-addressed final - a DLL named by its key, a split partition object named by its
partition key - already holds the bytes this build made. A final named by position holds the previous build: the
link set of a pinned `-output` (a plan with no DLL key), and, with the obj cache off, the split
partition objects, named `<output>.p<N>_<tag>` by their place in the module order. Those publish
with `replace`: the existing final is removed first. A final that survives the removal (a DLL
another process holds) keeps the previous build, and the reopen that follows the link reports the
mismatch.

## A function nothing outside JIT code calls gets a panic wrapper {#panic-wrappers}

Every emitted function is a pair: the implementation, with typed arguments, and the wrapper the
interpreter calls, `(context, vec4f* args, cmres)`. A wrapper that calls the implementation is a
caller LLVM knows nothing about, so the implementation's arguments carry no facts - no range, no
constant. When every call of a function sits in emitted code, its wrapper's body is one
`jit_exception` call that names the function, and the implementation's callers are the ones LLVM
sees: an argument every caller passes as 0 to 7 is `range(i32 0, 8)`, and a branch that needs
another value is deleted.

A function with an outside mark keeps its real wrapper in every state (`has_outside_mark`,
`daslib/llvm_jit_plan.das`): `[export]`, a function the runtime runs (`[init]`, `[finalize]`, their
late forms, a macro's init), a macro function, a function whose address is taken, a lambda or
generator body, a `[pinvoke]` function, and a structure's initializer, which type info finds by
hash. So does a function that a body of the JIT set, or a global's initializer, takes by `@@`: the
compiler's own address flags are set only when the taker and the function share a module, so
`settle_panic_wrappers` walks those bodies itself. For the rest `JitWrappers` (`daslib/llvm_jit_plan.das`) names three states:

- `wrapper` - the real wrapper. An AOT object and an AOT host take it: there the interpreter runs
  or replaces any function.
- `panic` - the panic wrapper. `-exe` and `-lib` take it: no interpreter runs beside the code.
- `automatic` - the panic wrapper, unless an interpreted function or a global uses the function
  (`settle_panic_wrappers`). A JIT run takes it, in memory or from the DLL cache.

`jit_mode_wrappers` is the mode's choice and `--jit-wrappers=wrapper|panic|auto` names a state over
it (`jit_wrappers_of`). `jit_env_salt` folds the state, so two states never share a cached DLL. The
set itself is a JIT-only input: an interpreted function that starts to call a JIT function changes
that function's wrapper and no AOT hash, so `fold_panic_wrappers` folds each panic wrapper after its
function's name into `fold_jit_only_inputs` (`#hint-folds`). The plan settles the set over the
candidates, before either key; the emitter settles it again over the functions it emits, because a
candidate the content gate drops runs interpreted and its callees need real wrappers. In an exe or
a library a wrapper is private and only a registration refers to one, so LLVM drops the others in
either state; the state changes the code of a JIT run.
