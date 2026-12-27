# dasLLVM Architecture - the JIT entry and the cache hit

Companion of `ARCHITECTURE.md` (its jit backend pipeline section routes here). Contract: `ARCHITECTURE_COMMON.md` (repo
root). This document carries how a program reaches the JIT, what a DLL cache hit costs, what the
keys fold beyond the AOT hashes, and how a build's files are published.

## Three modules where there was one

`daslib/just_in_time.das` - the JIT driver, the module a program compiled with `-jit` gets -
requires `llvm_jit_link.das`, which requires the emitter. The driver is split by what a cache
hit runs:

- `llvm_jit_plan.das` holds everything `run_jit` decides before it touches LLVM: the resolved
  options (`JitPlan`, `make_jit_plan`), the candidate set, the DLL key (`jit_dll_basename`,
  `jit_env_salt`, `LLVM_JIT_CODEGEN_VERSION`), the DLL probe (`probe_dll`, `get_dll_missing`),
  the extern-slot resolution (`DllExternResolver`, `resolve_dll_externs`) and the sim-node
  install (`install_dll_functions`). Its one use of the LLVM bindings is the three host
  queries the key folds - default triple, host CPU name, host CPU features.
- `llvm_jit_link.das` is the entry: the `jit_llvm` simulate macro, `run_jit_linked`, and the
  `[finalize(late), no_jit]` finalizer, which frees the jit state when the last sharing context
  goes and LLVM's process globals with the module's own macro context.
- `llvm_jit_run.das` holds `run_jit`, the emitter's driver: `run_jit_linked` calls it in the link
  module's macro context. An in-memory engine is disposed by `free_jit_engine` of the `jit`
  module, so a context that outlives the emitter still frees it.

`run_jit_linked` computes the plan, and when the plan is a content-addressed or pinned DLL with
candidates it opens the DLL and probes it. A hit binds in place: `mark_jit_selection` makes the
program's jit selection (`Program::jitSelected`) the functions the DLL holds, `resolve_dll_externs` fills
the DLL's extern slots, `install_dll_functions` points the sim nodes at the DLL's code, and
`set_jit_state` records the handle. Everything else - a miss, an exe, a wasm, an AOT object,
compile-only, an in-memory run, a static host - calls `run_jit`. The emitter recomputes the same
plan - its inputs are the program and the command line - and takes the pipeline `ARCHITECTURE.md`'s
"The jit backend pipeline" describes. A hit runs none of the emitter's code. The emitter's modules
are walked with the driver, ahead of the script (`src/ast/ARCHITECTURE_COMPILE_MODULES.md#program-extra-modules`),
so every `-jit` process reads them from the script's module cache.

## The key folds the candidate set

`jit_dll_basename` folds the AOT hashes of the CANDIDATES - every function the context holds
that the policy selects, `[no_jit]` aside - not of the functions the emitter finally emits -
and their names through `fold_jit_only_inputs` (`#hint-folds`).
The emitter's content gate (`DisableJitVisitor`) drops candidates it cannot lower, but the
gate is a function of the candidates, the emitter version and the target, all of which the
key folds, so one key still names one DLL. What the hit path gains is that it never runs the
gate: `probe_dll` binds a candidate the DLL holds under a matching hash, leaves one the DLL
lacks to the interpreter (the gate dropped it at codegen), and calls a candidate held under
another hash, or a `[no_jit]` function the DLL holds, a miss. A DLL that binds nothing is a
miss too: a pinned `-output` path is one name for every program pointed at it, and a DLL
another program wrote holds none of this one's functions. A program with no candidates never
calls the emitter - the link module logs the interpreted run and returns. An extern slot the
process cannot fill on a hit - a builtin with no interop address here, a handled type's helper
from a module this process lacks, process facts the key does not fold - is logged and handed to
the emitter, whose content gate decides again and rewrites the DLL, where a panic would repeat
on every run against the same name.

The candidate set reads the CONTEXT, not the `used` flag alone: `get_function_by_mangled_name_hash`
answers whether the simulated program holds the function. What a compile's symbol-use passes
compute lives on its own `Program` (`src/ast/ARCHITECTURE.md#program-scoped-symbol-state`), so
this program's answers stand; the context check is the second line, for the window inside one plan.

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
it and nothing else of the link module - `[no_jit]`, calling `release_jit_state` and, in the
module's own macro context only, `LLVMShutdown`. A das helper on that path would put its module's
functions into every program's DLL. `llvm_exe.das`'s standalone-exe sweep skips `llvm_jit_link`
the way it skips `llvm_func`: an exe has no jit state to free, and the strict sweep refuses a
`[no_jit]` function otherwise.
A batch of programs in one process (dastest) exercises the finalizer and the emitter: a program that fails inside the
emitter must drain the codegen accumulators (`reset_codegen_accumulators`) on its way out, or the
next program's fileinfo ctor asserts on names that belonged to the last one.

## The hint folds key what the AOT hash cannot see {#hint-folds}

A function's AOT hash walks what simulation reads, so an input only the backend reads is invisible
to it: loop-hint annotation arguments, `[llvm_code]` generator arguments, `[hint(...)]` arguments
other than `unsafe_range_check` (they become LLVM function attributes - `alwaysinline`,
`noalias=`, `optnone`) and
`[never_fast_math]` (`ARCHITECTURE_FAST_MATH.md#never-fast-math`). None of them has a SimNode, so
changing one alone leaves the AOT hash identical, and the cache would serve the old code back.
`fold_loop_hints`, `fold_llvm_code_hints` and `fold_function_hints` (`daslib/llvm_jit_plan.das`)
fold them per function, and `fold_jit_only_inputs` chains them with the extern slot names
(`ARCHITECTURE_CODEGEN_IDENTITY.md#extern-slot-names-key`): it is the one fold both cache keys
take - the DLL key and each split partition's key - beside the AOT hashes, so an input added to it
reaches both. It starts with `fold_function_names`, every function's mangled name: the DLL and a
partition object hold each function under that name, and two functions with one body share an
AOT hash, so without the name a rename keys the same artifact, which holds no symbol under the
new name. `fold_function_hints` folds each annotation after its function's mangled name:
the key is a sequence of tokens, so without the name a marker moved from one function to another
folds to the same key and a warm cache serves code where the wrong function carries it.
`fold_loop_hints` folds one token per loop ahead of that loop's hints, for the same reason: the
token keeps each loop's place in the sequence, so a hint moved to another loop, in the same
function or in another one, changes the key.
`fold_strict_aliasing_exclusions` folds the typed model's verdict the same way, after the name of
each function it untags (`ARCHITECTURE.md#pointer-alias-model`): the verdict is computed over the
whole candidate set in `make_jit_plan`, before either key, and a body in one partition can flip a
function's verdict in another, so a partition key without it would serve a tagged object back.
`fold_partition_local` folds the name of each function kept local to its partition
(`#partition-local`): another module's first call of one needs its symbols back, and no AOT hash
of its own partition changes.
`fold_solid_globals` folds the place of each solid-context global a function uses, after the
global's name. Code addresses such a global as the globals block plus that constant, and the block
holds the used globals of every module, so a global the main file gains moves the globals of a
module that does not require it; no AOT hash and no sources key of that module states the place.

## An artifact is published by rename {#artifact-publish}

Codegen writes each artifact under a temporary name and publishes it by renaming it to its final
name: `publish_object` (`daslib/llvm_jit_run.das`) moves one file, `publish_link_set` every file
the DLL link produced. Rename replaces an existing writable file on both Windows and POSIX.
If rename fails and a final still exists, the temporary is discarded without logging.
A content-addressed final - a DLL named by its key, a split partition object named by its
partition key - already holds the bytes this build made. A final named by position holds the previous build: the
link set of a pinned `-output` (a plan with no DLL key), and, with the obj cache off, the split
partition objects, named `<output>.p<N>_<tag>` by their place in the module order; the entry
partition of a split exe is named so with the cache on as well. Those publish
with `replace`: the existing final is removed first. A final that survives the removal (a DLL
another process holds) keeps the previous build, and the reopen that follows the link reports the
mismatch.

## What a compile frees {#compile-heap}

The JIT runs in macro contexts that live as long as the process, on a persistent heap with no
garbage collection: what a compile does not free stays until exit. `options force_inscope_pod` in
every file of the JIT frees the local containers of a function that has no `unsafe`; an LLVM
handle, a pointer to a struct with no fields, counts there as a plain value. A visitor or a table
object made with `new` goes to `drop_object`, and a constant pointer the C API takes as a mutable
one to `as_mutable` (both `daslib/llvm_dll_utils.das`): each holds the `unsafe` so that its caller
has none. `forget_jit_module` (`daslib/llvm_jit_run.das`) frees the tables of the module being
built, after a finished compile and after a failed one. A compile that panics - a bad hint, a
failed link - keeps the rest, its visitors and its plan: a panic skips every scope exit.

A global table that every compile fills again (`g_panic_wrapped`, `g_strict_aliasing_excluded`,
`g_fn_types`) is cleared and keeps its memory for the next compile. Strings are interned,
so a second compile of the same program adds only the lines that report its timings. A `+` of two
strings builds its result without the intern lookup, so a string made on every compile is one
interpolated string. A compile
that publishes an artifact under a new name also adds that name to `g_published_names`: the sweep
of the DLL cache keeps every file this process published.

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
candidate the content gate drops runs interpreted and its callees need real wrappers. In a library
or an exe of one unit a wrapper is private and only a registration refers to one, so LLVM drops the
others in either state. A split exe keeps the wrapper of every function that is not partition-local
(`#partition-local`), and there the state decides its body.

## An implementation with one caller is inlined by its cost {#one-caller-inlining}

LLVM takes 15000 off the inline cost of a private function that has one use: inlining it lets LLVM
delete the function, so the code gets smaller. In a build of one unit an implementation is private,
and one call is often its only use: a panic wrapper does not call it, and an exe or a library drops
the wrapper. With the bonus, a slow path of any size that a hot loop calls from one place lands
inside the loop and takes its registers and its instruction cache.

`run_pass_pipeline` (`daslib/llvm_jit.das`) keeps the bonus out and the callers' facts in. It
first runs the passes that read every caller of a private function (`CALLER_FACT_PASSES`: constants
and ranges of arguments, dead arguments, the calling convention).
`externalize_one_use_impls` then makes external and hidden each implementation that has one use,
except an `alwaysinline` or `noinline` one, which LLVM does not inline by cost. The default pipeline
inlines such a function only under the inline threshold (`LLVM_INLINE_THRESHOLD`). After the
pipeline the linkage goes back, and `globaldce` deletes what was inlined.

The uses are counted once, before the default pipeline. A function that drops to one use inside it
still gets the bonus, and so does the body of a block literal, which carries no `JIT_IMPL_ATTR`. A fact about
the caller that only the default pipeline uncovers does not reach an externalized function.

LLVM turns a pointer argument into the values read through it only in a private function, so an
externalized function keeps its pointer arguments, as every implementation does under split modules.
That pass does not run early: ahead of the inliner it would also move the reads of small helpers
into their callers, where they lose their alias scope.

A size build (`--jit-size-level`) externalizes nothing, since the bonus makes its code smaller. A
build with `--jit-opt-level=0` inlines `alwaysinline` functions alone, whatever they cost. An `-exe` with
`--jit-lto` is not covered: the implementations in its partitions are external already, and the
linker makes them private and inlines by LLVM's own rule.

## An always-inline function only its own partition calls leaves no copy {#partition-local}

Every call of an `[hint(alwaysinline)]` function has its body already, so the function's own pair
is waste. It is also the most expensive code in the object: a kernel helper takes its format as a
constant argument, a caller keeps the one arm it names, and the standalone copy carries all of
them. LLVM deletes a function nothing names, and three things name a pair: the function table of
the DLL cache (`emit_jit_fn_table`, `daslib/llvm_jit_run.das`), the public wrapper the in-memory
engine finds by name, and, under split modules, the external symbols a sibling partition links to.

`settle_partition_local` (`daslib/llvm_jit_plan.das`) collects the `alwaysinline` functions that
have a panic wrapper (`#panic-wrappers`: nothing outside JIT code calls them), that no global's
initializer uses and, under split modules, that no function of another module calls. The pair of
such a function is private in every mode and nothing names it - not the function table, not the
entry partition of a split exe (`ARCHITECTURE_EXE.md#split-exe-slots`), not the install of the
in-memory engine - so LLVM inlines it and deletes it. Under `--jit-wrappers=wrapper` (the state an
AOT object takes) every function keeps its real wrapper and the set is empty.

The function table still lists such a function, by its name and hash with no wrapper. A cached DLL
is probed for it like any other function, and the run that loads the DLL walks its body for the
extern slots the inlined copies read: a slot holds the address the compiling process gave it, and
only that walk fills it again. The install finds no wrapper and leaves the function on its
interpreter body.

In a JIT run a caller the set did not foresee therefore still runs the function. A split exe has
no interpreter: a call from another module the set misses fails the link
with an undefined symbol, and the entry partition skips a function it does not find, so a missed
mark or `@@` shows only at run time.

Under split modules the set depends on the modules that come after a function's own, so
`fold_partition_local` keys it (`#hint-folds`): the first call another module makes re-emits the
partition the function is in.
