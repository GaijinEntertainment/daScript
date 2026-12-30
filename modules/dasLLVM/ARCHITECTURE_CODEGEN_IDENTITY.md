# dasLLVM Architecture - codegen identity and the DLL cache

Companion of `ARCHITECTURE.md` (its codegen identity section routes here). Contract:
`ARCHITECTURE_COMMON.md` (repo root).

## Codegen identity - the DLL cache

Jit DLLs are content-addressed: `jit_dll_basename` (`llvm_jit_plan.das`) folds the candidate
set's per-function AOT hashes (`ARCHITECTURE_JIT_ENTRY.md`, the section "The key folds the candidate set"), the JIT-only inputs
`fold_jit_only_inputs` collects (`ARCHITECTURE_JIT_ENTRY.md#hint-folds`), the program's sources
key (`#sources-key`), `LLVM_JIT_CODEGEN_VERSION`,
and `jit_env_salt`'s build and host inputs - the opt/size levels, prologue and debug-info flags,
the target triple and the rest - same inputs, same filename, cache hit. AST-level changes therefore self-invalidate through the function hashes;
**emitter-level changes do not** - a change that alters generated machine code for identical
inputs (IR generation, target-machine setup, `[llvm_code]` generators, the jit ABI) is invisible
to the key and silently serves stale code from cache unless `LLVM_JIT_CODEGEN_VERSION` is bumped. Stamped `[llvm_code]` *arguments* are not
emitter-level: they fold into both cache keys per function (the hint folds), so a change that
merely re-selects which perm gets stamped - the `[tune]` machinery - self-invalidates with no
bump. "The jit call ABI" is the contract between the
generated code and the engine: the generated function signatures and name scheme
(`create_uid_nodes` / `get_dll_fn_name`), the prologue shape (`jit_emit_prologue`), the
`LlvmJitFlags`/`LlvmJitMode` inputs to the emitter, and the extern-resolution surface the install
phase binds (`DllExternResolver`, `generate_llvm_code`, `instrument_jit`). A pinned `jit_output_path`
bypasses the content-addressed name entirely; its probe compares function hashes only, which is why
the summary line asserts the opt-level tag only when the tier is actually known.

### The split obj cache - positional invalidation {#split-obj-cache}

Under `--jit-split-modules`, each per-module partition object is content-addressed too
(`--jit-obj-cache`, on by default under split): its key is the running fold of every module
hash up to and including its own - per-function AOT hashes and the JIT-only inputs
`fold_jit_only_inputs` collects, symbol names among them - combined with `jit_env_salt`, the ONE helper both the DLL key and the partition
keys fold their config/environment inputs through (a component folded into one key but not
the other would let a config change link stale objects). The chained prefix makes
invalidation **positional**: module order is topological, so a change in module j re-keys
every partition from j on, while everything before j links its cached `.o` - the probe is
bare file existence, before any per-partition LLVM state is created, so a hit skips
declaration, irgen, and the optimize/emit pool outright. The one input that looks past j is the
fold over later modules' uses (`ARCHITECTURE_JIT_ENTRY.md#hint-folds`): a first call from j of a
partition-local or panic-wrapped function re-keys its partition too. Three consequences for consumers:
**require order is the cache layout** - a module you edit often belongs as late in the
require chain as its dependencies allow (registration-only requires, like the dasLLAMA GPU
tiers, belong at the END of an umbrella, not in a root module everything depends on); a
rename-without-body change still re-keys, because `fold_jit_only_inputs` folds symbol names,
not just function hashes; and **a process collects only what it wrote itself** - after a link,
`jit_gc_stale_dlls` deletes the artifacts this process published that the current link set
does not name, and leaves every file an earlier process wrote. Those stay until a sweep
(`#jit-cache-sweep`).

### A split exe's objects in the cache {#split-obj-cache-exe}

A split `-exe` uses the same cache (`#split-obj-cache`), in the program's own
`.cache/daslang/<namespace>/` under the working directory, wherever its `-output` goes. Three
things differ from a DLL's objects:

- **The key.** An exe's code is not a DLL's: its accessor slots are null until the entry fills
  them, its codegen level is pinned, and under `--jit-static` it calls the builtins by their
  symbol. `jit_env_salt` folds which of the three an object is for (`JitCodeForm`).
- **The slot names.** The entry partition declares every slot the other partitions define
  (`ARCHITECTURE_EXE.md#split-exe-slots`) and finds the names by collecting them while those
  partitions generate code. A cached partition generates none, so its names sit beside its object
  in `<object>.slots`. The list is published before the object and a hit takes both, so an object
  never serves without its names: a slot the entry does not know stays null, and the exe calls
  through it.
- **The entry partition is never cached.** It names functions of every module, so any edit
  changes it. Its object and the response file go with the link; a failed link drops the whole
  set, the slot lists too, so a broken object is not served again - unless the `-output` cannot be
  replaced (on Windows, an exe still running), which no object causes.

Four things keep a split exe's objects out of the cache; the build emits every partition and says
which of the four it was:

- `-jit-no-cache`.
- `DAS_TUNE_MODE=fat`. A fat clone calls class copies of its callees, and a copy carries marks no
  key folds (`ARCHITECTURE_STAMPED_KERNELS.md#fat-class-copies`).
- A program with no sources key (`#sources-key`).
- A cache folder that cannot be written. An exe's `-output` can be writable where the working
  directory is not, so the build goes on without the cache.

An exe has no key of its own, so the link list a sweep reads (`#jit-cache-sweep`) is named by the
fold of its partitions' keys.

An LTO link takes bitcode and uses no cache.

### The sources of the program's modules are a key input {#sources-key}

Generated code copies the runtime's description of a type - for `typeinfo rtti_typeinfo`, a
class's info, the type header of a heap `new`, the argument tables of an interop call - as
constant data, and no function's AOT hash covers the layout the description states: a structure
that gains a field leaves the hash of every function that reads its description as it was. So
`jit_dll_basename` folds `program_sources_key` - a key per das module of the program's library,
the JIT emitter's own modules among them, of its source, the inputs its macros pinned and the
policies it compiled under
(`src/ast/ARCHITECTURE_COMPILE_MODULES.md`, the record key of a module and of a program) - and
each split partition's key folds `module_sources_key` of its own module, the same sum over that
module and every module it requires, so a structure another module declares re-keys the
partition that copies its description. Any source edit therefore keys a new DLL, a comment
among them, and re-keys the partitions from the edited module on. The sum folds no binary: a
rebuilt runtime keeps its DLLs, and what the runtime bakes into generated code stays the salt's
to fold. A policy that names only where the artifact goes (`jit_output_path`) is no part of it.
A program with no sources key has no DLL cache: its run compiles on the in-memory
engine and says so.

### The runtime's type layouts are a key input {#handled-layouts-key}

Generated code bakes the size of a handled (C++-bound) type and the offset of each of its fields
as constants, and no AST hash sees either: a C++ member added to a bound class moves every field
behind it while each function's source stays the same. `jit_env_salt` therefore folds
`handled_layout_hash` - one term per handled type annotation (module, name, size) and, where the
annotation binds a structure, one per field (module, type, field, offset), over every module of
the compiled program's library, summed so the order of the walk is no input. The library is the
modules its module group already held plus the ones the program requires; a module another
program of the process loaded on demand is not in it, so it does not re-key this one. A rebuilt
runtime whose layouts moved keys a new DLL and new partition objects; a rebuild that moved none
hits the cache. The walk costs tens of microseconds, so every compile
takes it. What the salt does not see is a bound type's behavior behind an unchanged layout -
that is `LLVM_JIT_CODEGEN_VERSION`'s job.

### A sweep deletes what no run used {#jit-cache-sweep}

A cache folder accumulates: every key a program ever had leaves its DLL, its link by-products
and its partition objects there, and a process collects only what it wrote itself
(`#split-obj-cache`). Under `DAS_JIT_MANIFEST=<dir>` a run records every cached DLL it uses: a
cache hit and a write each leave an empty file `<folder>.<key>` in the directory - one file a
DLL, so processes running in parallel share no file - and a write also leaves `<key>.files`
beside the DLL, naming the objects it was linked from, one name a line. A
content-addressed DLL is recorded; one at a pinned output path has no key and is left out. A split
exe that uses the object cache is recorded too, under the fold of its partitions' keys, and its
`.files` names its cached objects and their slot lists. The
x86-64 JIT of dasAsm records each blob it loads or writes the same way, from the same
`jit_manifest_record` (`daslib/jit_env.das`), but none under `-output`, so one sweep tends both JITs' cache
folders. `jit_sweep` (`daslib/llvm_jit_sweep.das`,
the jit tool's `--sweep`) keeps, in each `_anon_*` folder the manifest names, the files that
carry a recorded key's prefix and the objects that key's `.files` lists; it deletes the
folder's other files, and deletes whole every `_anon_*` folder the manifest does not name. A
DLL written before the list existed keeps its own files and loses its objects, which the next
miss re-emits. A missing or empty manifest sweeps nothing: it is a run that recorded nothing,
not one that used nothing. A program dastest serves from its result cache is not compiled, so
its DLL is not recorded and a sweep deletes it.

### Extern slot names are a key input {#extern-slot-names-key}

Generated code reaches a builtin, an interpreted callee, a `@@` function address, a constructor,
a handled type's `at`/`each`/`new`/`delete`/`clone` and the table helpers through address slots
the DLL exports by name, and a cache hit refills them by name (`DllExternResolver`); a name the
DLL does not export is skipped, because a slot lowered inline is absent by design. The names
carry what no AOT hash sees: the callee's mangled name, and the mangled type of a handled
operand, `const` and `&` included - a `var` local turned `let` keeps every function's hash while
renaming its `at` slot. A DLL keyed the same but exporting the old name would keep that slot's
codegen-time address, from a process long gone. So `fold_extern_slot_names` runs the resolver
itself in a fold-only walk, which takes each slot's name and stops before any address is
computed - `UidNodes.hints_only` returns the hint without the namespace - and
`fold_jit_only_inputs` brings the fold into both keys. The walk folds a call's slot whether or not
the callee is jitted: which callees are is decided after the key, and a link that falls back to
the emitter plans again with that selection set, so a key that read it would differ between the
two plans of one program. The fold is therefore a superset of the slots any load binds, and the
same for every plan. Each hint names its subject by mangled name, mangled-name hash or table key
`Type`; an interpolated node's text changes every run, which would re-key every run.

A name says only what the slot binds, never which function or node uses it (`UidNodes.get_slot`),
so every use of one name shares its slot. A number given to a node follows the program's other
functions, and a split partition's key does not cover the modules after its own: a number left out
of the fold makes a hit look for a name the object does not export, and the slot keeps its
codegen-time address; a number taken into the fold recompiles the partition for nothing. The hint
of every `UidNodes` slot but a call target's starts with its kind between backticks, so `@@foo` and
a function named `addr_foo` keep two slots. A call target's mangled name can start with a backtick
too: `` `is`Foo `` for an `operator is`, `` `ctor`<hash> `` for an instance of a generic `ctor` the
program declares. That hash is a number and no function's name starts with one, so the hint is
never a constructor's.
