# dasLLVM Architecture - the standalone exe

Companion of `ARCHITECTURE.md` (its standalone exe section routes here). Contract: `ARCHITECTURE_COMMON.md` (repo
root). This document carries what `inject_main` (`daslib/llvm_exe.das`) decides for a standalone
exe at build time and what the exe does at startup before its init script runs.

## Wasm module constructors {#wasm-module-constructors}

Wasm module constructors and their matching destructors use the normal user
priority 65535. Emscripten reserves priorities 0-100 for its stack, allocator,
main-thread state and filesystem. FileInfo initialization assigns filenames to
owning strings, so a filename that exceeds inline storage allocates. It runs after
those runtime constructors, when the threaded allocator can read the main thread's
identity. Native module priorities remain 0. `web/test/fileinfo_constructor.cjs`
(repo root) exercises optimized threaded wasm64 startup and exception recovery
with a long source filename.

## The require-resolver rows

`inject_main` decides the exe's link - the runtime-only library, or the whole compiler library
when the program registers every builtin module, ships a dynamic module, or reaches a
compiler-lib module - and emits the `register_native_path` rows the host's module scan loaded
only under the whole-lib link, once, after that decision. The rows feed the compile-time
require resolver (`FsFileAccess::getModuleInfo`), which lives in the compiler library: a
runtime-only exe has no compiler and can never reach them, and every row it would carry is a
startup `jit_register_native_path_resolve` call - one exe-file lookup and one stat per row, for
every row the host scan loaded - and a build-machine path baked into the binary. A whole-lib exe
(the internal `jit.exe`, which compiles scripts at run time) still carries every row, re-rooted at run
time the way dynamic modules are.

## A global initializer's addresses are filled at startup {#exe-global-init-walk}

The exe emitter leaves every address global - a `@@fn` value, a handled type's `new`, the
table accessors - null and private, since a JIT-process address means nothing in the exe, and
`collect_external_functions` walks the used functions and the used global initializers at
startup to store the exe-resident address into each, registering the function with the context
on the way. The walk covers a promoted das module - one declared `module X shared`, which the
front end promotes and marks `builtIn` like a C++ module - because its initializers are program
code `init_globals` emits like any other; only the C++ modules, which have no das initializer to
walk, are skipped. A shared module's global that holds `@@fn` is the shape daslib's dispatch
tables and icon catalogs take, and a walk that skips such a module leaves the Func null: nothing
references the function, LLVM drops it, and the first invoke throws.
`tests/llvm_exe.das` holds the shape.

## A split exe's accessor slots {#split-exe-slots}

An exe built with `--jit-split-modules` emits one partition a das module, codegen in parallel,
and gives the entry (`main`, the registration, `init_globals`) a partition of its own. Every
function's pair is declared there, but for the partition-local ones
(`#split-exe-partition-local`), so the entry names them and the link resolves each to its
partition. The accessor slots the startup walk of `#exe-global-init-walk` fills - a builtin's address, a function
address taken in a body, a table method - live in the partitions that use them, so under a split
exe (`g_jit_split_exe`) a slot is one `weak_odr` null definition shared across the partitions:
weak, not linkonce, because a partition whose only local use the optimizer removed must still
carry the definition the entry stores into (the DLL split's linkonce slots carry a baked address
and may vanish); its load is never `invariant`, which would fold the null; and every slot name a
partition created lands in `g_split_glob_names` for the entry partition to declare before
`inject_main` runs (a slot the entry itself creates, and a slot it declared before creating, is
looked up by name, never added twice). Nothing in a split exe is exported: the wrappers the entry
calls are plain external, the pairs of block literals and class copies
(`ARCHITECTURE_STAMPED_KERNELS.md#fat-class-copies`) are private, since only the partition that
emits one refers to it, the slots carry no DLL storage class, and the per-function hash globals
of the DLL rail are not emitted, so the exe has no export table and no import library beside it.
The partitions' objects stay in the program's cache folder
(`ARCHITECTURE_CODEGEN_IDENTITY.md#split-obj-cache-exe`); with the cache off, and under LTO, they
go with the link beside the response file, whether the link succeeded or not. `tests/llvm_exe.das` holds the shape: a
body-level `@@`, a global table literal whose accessor a partition collected first, and the
announces of each form.

## A function only its own partition reaches leaves no copy {#split-exe-partition-local}

A partition calls a function of another one through the link, so a split exe emits a function's
implementation and wrapper as external symbols, and LLVM keeps an external symbol whether or not
anything calls it. For an `[hint(alwaysinline)]` function that copy is waste: every call has its
body already. It is also the most expensive code in the object. A kernel helper takes its format
as a constant argument; a caller keeps the one arm it names, and the standalone copy carries all
of them.

`settle_partition_local` (`daslib/llvm_jit_plan.das`) collects the `alwaysinline` functions that
nothing outside their own partition refers to, and their pairs are private: LLVM inlines them and
drops them. A function keeps its external pair when any of these reaches it:

- a function of another module, or a global's initializer, which the entry partition emits;
- an outside mark or an `@@`, the functions that keep a real wrapper
  (`ARCHITECTURE_JIT_ENTRY.md#panic-wrappers`): the entry registers or calls them. Under
  `--jit-wrappers=wrapper` every function keeps one, so the set is empty.

A call from another module the set misses fails the link with an undefined symbol. The entry
partition skips a function it does not find, so a missed mark or `@@` shows only at run time. The
set depends on the modules that come after a function's own, so `fold_partition_local` keys it
(`ARCHITECTURE_JIT_ENTRY.md#hint-folds`): the first call another module makes re-emits the
partition the function is in.

## The split exe's LTO link {#split-exe-lto}

With `--jit-lto` (`resolve_split_options`: a host-target exe, no `--jit-target` - no cross-target arm
has run the link; `--jit-split-modules=0` turns it off; on a POSIX box the driver
is `clang++-<bundled LLVM major>` or a `clang++` at least that new unless `--jit-path-to-linker`
names another, since a GNU driver handles no bitcode and an older driver reads none of it - with no
such driver on PATH the exe links without LTO, and the exe tests gate their LTO cell through
`lto_driver_missing`; a mingw host's default driver is already a clang) the partitions leave as bitcode
after the pool's optimize pass and no object emission (the pool skips a job with no object path),
the module triple the one the target machine carries (`host_jit_triple` where the host's toolchain
differs from LLVM's default), every function stamped with the cpu and features the target machine
would carry (`stamp_target_attrs` over `default_target_cpu_features` - lld's LTO backend builds its
subtarget from the module, not from a machine; a function already naming its cpu, a fat-mode clone,
keeps it), and the link runs regular LTO - one merged module, its optimization serial - at level 3,
the codegen level every exe pins (under LTO the linker is the codegen), with `lto_linker_args`:
`/opt:lldlto=3` through lld-link, `-flto -O3` through the POSIX driver. `DAS_JIT_PROBE_LTO` is the DLL path's dev twin of the rail and takes the same stamp
and the same object-free pool; it never reaches an exe.

## Browser lifecycle entry {#browser-lifecycle-entry}

`inject_main` runs strict standalone-function collection before selecting an entry
path. On a wasm target, exactly one emitted zero-argument `update` returning void,
int, or bool installs the browser lifecycle, with optional `init` and `shutdown`,
and needs no native entry function. Other paths require the requested native
entry. Entry validation follows lifecycle selection so a browser-only module can
build without weakening the checks on its included functions.

## Dynamic module startup {#dynamic-module-startup}

`collect_external_functions` completes the emitted `initialize_modules` body after
walking extern references, which can discover dynamic libraries beyond the require
walk. On native targets, deferred dynamic-module loads retry after these
registrations and before `jit_initialize_modules_done` initializes module bindings.
A retry after binding initialization leaves functions from a deferred library
unregistered. Exe startup uses `jit_finalize_dynamic_modules`; emitted library
startup uses `jit_lib_finalize_dynamic_modules` so a failed load reaches the host
without aborting its process. Register-all tools retain the module scanner's Quiet
optional-load policy; unrelated unavailable descriptors do not become fatal.
