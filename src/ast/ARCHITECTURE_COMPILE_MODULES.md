# src/ast architecture notes - compiling the required modules

Companion to `ARCHITECTURE.md` in this folder.

## The module DAG (`ast_compile_modules.cpp`) {#compile-dag}

`compileModules` compiles every module the prerequisite walk found; every caller goes through it,
and it returns the errors of the module that failed. The walk lists modules in post-order, so
dependencies come first. A module's edges are the `require`s in its file, and every `!inscope`
module before it in walk order (`#comment-readers`).
With `compile_threads` above 1 the modules run as `JobQue` jobs: a module starts once its
dependencies are done, longest remaining chain first. No job waits for another, so the queue
cannot deadlock.

`compile_threads` 0 is the `JobQue` thread count. A build with no threads - wasm without
`-pthread` - compiles in walk order whatever the count, since it cannot start a worker.

`options log_compile_dag` prints the graph with measured times and the best possible schedule,
and names the first module of the walk-order tail (`#walk-order-tail`) and every module whose
macros nest a compile.

## Compile workers {#compile-workers}

Each job compiles one module on its own `daScriptEnvironment` copy and writes only its own result.
When all jobs finish, the main thread registers the modules in walk order, so shared tables have one
writer. Jobs share the compile's `FileAccess`: it is locked, since the walk already loaded every
file, and jobs only borrow the pointer, since its reference count is not atomic. A locked access
loads no new file, and a `.das_project` access runs its project context under that context's lock.
A frozen module is read-only: a job reads its globals' access flags but never stamps them. A
`Visitor` stores every child it passes back into its node, so a walk that only reads - the printer,
the inliner's clone shape - is a `ConstVisitor`, and the printer keeps the levels that place its
brackets in a table of its own: walking or printing a frozen module's AST writes nothing. A dynamic module loaded on demand by the walk freezes like the ones
loaded at startup, since iterating an unfrozen table stamps its lock, and a module freezes with the
alias cache of every type on its root filled, since a type fills it on first read.

## The cached prefix {#cache-prefix}

The module cache is one stream in walk order. Modules are read from it in order until the first
stale record; the rest compile as jobs, and the main thread then appends their records in walk
order. A warm compile is a sequential read.

## The record prefix hash {#module-cache-prefix}

Every module the walk serves from the stream or compiles from source gets a record key: the
fields its record header carries (file name, size, content hash, flags, the inputs its macros
pinned, its require names and declarations), laid out by the same writer the stream uses, and the
policies the module compiled under. The writer chains the keys in walk order, starting from a hash
of the stream's path, and keeps the chain at each module on the module group
(`ModuleCacheState::prefixByFile`). The stream's name already folds the binaries, the host's command
line and the `DAS*` environment, so equal prefixes at a module mean that every module up to it
came from the same inputs. `module_cache_prefix_hash` answers it for a program's own module, and 0
with no cache writer installed. A JIT that caches a context's code keys the cache by the prefix at
the context's module: it is known once the module is served or compiled, before any body is
simulated. Modules compiled as jobs are appended after the jobs, so a macro context simulated
inside a job finds no prefix for its module yet; the program, simulated after the compile, always
finds one. A served record whose payload then fails to read is compiled from source, and its key
is chained again from the prefix before it, so the chain holds one key per module.

## Deadlock prevention {#deadlock-prevention}

A macro call holds its context's lock. A macro that calls `compile`, `invoke_in_context`
or a similar builtin can need a second context, so two such macros on two
threads could wait for each other.

Such builtins are marked `nestsCompile` where they are registered; a function that calls one gets
the flag too, and a macro module holding such a function is `macroNestsCompile`. A job never
builds such a module's macro context: the module and every module after it in walk order
compile on the main thread after the jobs (`#walk-order-tail`), where no other macro runs.

## Program extra modules {#program-extra-modules}

The host's extra modules (`FileAccess::addExtraModule`) are walked ahead of the script's modules
(`addExtraModules`, `ast_parse.cpp`): each is in the library of every module compiled after it,
and the DAG holds an edge from it to each of them. A JIT driver the `jit_driver` policy names
(`#jit-driver`) is walked ahead of them all, and a driver the host names as an extra module in
its place among them, so the driver's simulate macro is in the library of every module of the
script and can own the macro context of each (`ARCHITECTURE_SIMULATE.md#simulate-owner`).

A script that requires another file under an extra module's name fails the compile, two modules
of one name.

## The JIT driver {#jit-driver}

A program compiled under `jit_enabled` gets one more module when the `jit_driver` policy names
its file: the JIT driver, a module that requires a JIT's backend, whose simulate macro compiles
the program. `getJitDriver` (`ast_parse.cpp`) reads the policy; the driver's module name is the
file's stem. An empty policy is no driver: the program still compiles under `jit_enabled`, for a
host that runs a JIT itself. A host that adds an extra module named `just_in_time`
(`FileAccess::addExtraModule`) names the driver that way, and the policy is not read.

The compile never picks a driver. `getDefaultJitDriver` is the build's pick, for a host to
call: `daslib/just_in_time`, the LLVM JIT, where the LLVM library is in `lib/`; else
`asm/just_in_time_x64_asm`, the x86-64 JIT of dasAsm, on an x86-64 host; else an error. An
executable, a library and an object file are written by the LLVM JIT alone. `daslang -jit`
calls it when no `-jit-driver` names a file, and fails on the error: `-jit` never falls back to
the interpreter.

`get_jit_driver` gives a macro the driver's module name: the tune framework stamps nothing
under a driver that is not `just_in_time` (`tune_other_jit_gate`,
`daslib/tune.das`).

## Comment readers {#comment-readers}

A comment reader is one object per module, and every parse takes the readers of every built-in
module and of every module in its group, required or not: a reader sees every module parsed after
it in walk order, and holds that parse's state between its callbacks. So a module that installs a
reader is declared `!inscope`, which the require scan reads from its `module` line, and every
module after it in walk order depends on it in the DAG: each of them is parsed after the reader
exists, as in the sequential compile, while they still run in parallel with each other. A parse
that takes a reader holds one lock for the whole parse, so parses with readers take turns while
inference and macros stay parallel; the lock is recursive, for a parse nested on the same thread.

## The walk-order tail {#walk-order-tail}

A job learns that its module is nesting only when that module's compile ends. From then on no job
at or after that position starts, and the results of later modules that finished without it are
dropped. The main thread then compiles every module not yet registered in walk order, each
through the whole sequential pipeline, so from that position on the compile is the sequential
one: no module's macro context is built later than in it.
