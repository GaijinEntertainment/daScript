# daslang environment variables

Every environment variable daslang itself reads. Module-specific knobs live with their module -
dasLLAMA's ~146 are in `modules/dasLLAMA/ENVIRONMENT.md`, generated from `[EnvConfig]` struct
declarations in `dasllama/dasllama_env.das` (daslib/clargs) - each knob is a struct field loaded
once at context init; read sites touch `g_env_*` fields, never the environment.

Nothing here is required for normal use. These are diagnostic and tuning levers: reach for one when
you are measuring, bisecting, or working around a box, not as part of a build.

## Threading - the job queue

`DAS_JOBQUE_THREADS=N` means **N total compute lanes**, not N spawned workers: the queue creates
`N-1` workers and the calling thread is the Nth lane. It overrides `set_jobque_threads_cap()` and
the stock default (physical cores minus one). Set it before the queue is created; changing it later
has no effect.

| Variable | Type | Effect |
|---|---|---|
| `DAS_JOBQUE_THREADS` | number | Total compute lanes. Overrides the cap and the stock default. |

Not an env var despite the name: `DAS_MAX_HW_JOBS` is a **build-time** `-D` define, **wasm-only**
since 2026-07-02 - desktop gets `cores-1`. A pre-fix binary caps at 4 workers, so every threaded
number it produced is a 4-thread number.
| `DAS_JOBQUE_AFFINITY` | number | Worker affinity: `0` off, `1` ideal-processor hint, `2` hard mask. On a big SMT box the placement lottery can land two compute lanes on one physical core's SMT pair; `2` prevents it. On darwin mode `2` maps to QoS classification (macOS has no pin API) - unclassified workers demote under ambient load, so dasLLAMA defaults darwin to `2` at `[init]`; the env still overrides both ways. |
| `DAS_JOBQUE_LIMIT_ORDER` | flag | Constrain job ordering - a determinism aid when chasing a race, not a speed knob. |
| `DAS_JOBQUE_TEAM_EAGER_EXIT` | flag | Team workers leave as soon as their share is done rather than waiting at the barrier. |
| `DAS_JOBQUE_TEAM_RANK_GATE` | number | Team-dispatch rank gate. When set, it takes precedence over a box profile's own `team_rank_gate`. |
| `DAS_TEAM_PROF` | flag | Per-team dispatch profiling counters. |

| `JOBQUE_PROFILING` | flag | Compile the jobque marker rail in. Read at COMPILE time (`daslib/build_const` constant `JOBQUE_PROFILING_ENABLED` in `daslib/jobque_profile`): without it, `profile_tag`/`profile_marker` calls - and everything gated `static_if (JOBQUE_PROFILING_ENABLED)` - erase from the program entirely, so instrumented hot paths cost zero. `--jobque-profiling` on the command line is the argv twin (argv beats env). Interp/`-jit` resolve it per run; an `-exe` build bakes it. |

`set_jobque_affinity()` and `set_jobque_threads_cap()` are the programmatic equivalents; the
environment wins over both, which is what makes them usable for an A/B without touching source.

## JIT and kernel tuning (dasLLVM)

dasLLVM's knobs - the four `DAS_JIT_*` (force-features pair, `DAS_JIT_PROBE_LTO`,
`DAS_JIT_DUMP_HASHES`) and the `DAS_TUNE_*` family - are declared as `[EnvConfig]` structs in
`daslib/jit_env.das` and documented in the GENERATED
`modules/dasLLVM/ENVIRONMENT.md`; that file is the reference, this one just points at it. The
`[tune]` framework itself is `skills/tune.md`. Loading discipline note worth repeating: both
families load once at context init (`g_env_jit`, `g_env_tune`); `set_env_variable` arms tuner
CHILDREN, and in-process overrides go through the tune setters (`tune_set_noise_cv` and kin).

`--tune-quiet` / `--tune-verbose` on the application set `DAS_TUNE_VERBOSITY`, and it inherits
down the whole tuner process chain - the measuring code is two `popen`s below the process the
user typed the flag at. It gates only what a human sees: progress *events* are forwarded to a
capturing parent regardless, so `silent` under a supervisor still yields a full event stream in
the log.

## Logging

| Variable | Type | Effect |
|---|---|---|
| `DAS_LOG_LEVEL` | `trace` \| `debug` \| `info` \| `warning` \| `error` \| `critical`, or a number | Floor for `to_log`, read per call. Default `warning`. `print` is not filtered. |
| `DAS_LOGGER_LEVEL` | same as `DAS_LOG_LEVEL` | Floor for `daslib/logger`, read once at init; falls back to `DAS_LOG_LEVEL`, then `warning`. |

## Lint

| Variable | Type | Effect |
|---|---|---|
| `DAS_LINT_CONFIG_PATH` | path | Read this file instead of `<das root>/.lint_config`. |
| `DAS_LINT_DISABLE` | text | Comma-separated rule codes to turn off for one run (`DAS_LINT_DISABLE=PERF026,LINT017`). Applied last, so it overrides the config file. |

`DAS_LINT_DISABLE` is the "let me add a log line while I debug this" hatch: no source edit, no
config change, and it reverts the moment the variable goes away. Surrounding whitespace is ignored
and unknown codes are harmless. The `-no-lint` command-line flag turns off
every lint macro and the compiler's style rules; the compiler's semantic checks still run.

## Memory

| Variable | Type | Effect |
|---|---|---|
| `DAS_NO_HUGEPAGE_HINT` | flag | Linux: an allocation of 2 MB or more keeps its 2 MB alignment and drops its `MADV_HUGEPAGE` hint. The hint saves TLB misses on large panels; on a host whose memory is fragmented each hinted page fault waits on compaction, and fresh memory arrives several times slower. Read once, at the first such allocation. |

## Module cache

| Variable | Type | Effect |
|---|---|---|
| `DAS_MODULE_CACHE_LIMIT` | number (MB) | Size cap of the default module-cache directory (`.cache/daslang/module_cache/`, `skills/internal/build_and_debug.md`). After a run writes a record, the oldest records by mtime go until the directory fits; a record a run read counts as fresh. Default 4096; `0` turns eviction off; garbage keeps the default. An explicit `-module-cache <path>` is never pruned. Left out of the record key, with the three `DAS_DEPFILE*` variables below. |
| `DAS_MODULE_CACHE_DIR` | path | The folder of the default module cache in place of `.cache/daslang/module_cache/` under the current directory. Eviction under `DAS_MODULE_CACHE_LIMIT` applies to it. Empty means unset. Left out of the record key: it says where a record goes, never what is compiled. dastest sets it, when unset or empty, to `daslang_module_cache` in the system temp folder for itself and every process it starts. |

## Build integration

A build system wants to know whether a check still has to run. daslang answers the way a C
compiler does - `cc -MD -MF x.d` writes the headers it opened, ninja stats them and skips the
compile when none moved. Armed, daslang writes one Make rule at exit naming the sources a compile
read - the root, the modules it requires transitively, and the compile-time inputs a macro
pinned. What a program reads while it RUNS is not in it: a data file is not what the compile
required, and a build artifact belongs to another ninja edge. The flag form is `-MD -MF <path> [-MT <target>]`; the variables below are the form a build
edge uses, because they reach the processes it spawns - a dastest worker, a `daslang
-compile-only` a gate runs per file, a daslang-built `.exe` - and a flag reaches none of those.
Unset, nothing is recorded. None of them keys the module cache: they say where a record goes,
never what is compiled.

| Variable | Type | Effect |
|---|---|---|
| `DAS_DEPFILE` | path | Write the Make rule here. Every process that has it merges into the one rule, under a lock beside the file, so a parallel sweep still leaves exactly one. |
| `DAS_DEPFILE_TARGET` | text | The target the rule names. Default: `DAS_DEPFILE` with a trailing `.d` removed, the way `-MD` names the object it is writing. |
| `DAS_DEPFILE_EXCLUDE` | `;`-separated paths | Directories that contribute nothing. The build directory belongs here: a generated source is another edge's output, and naming one makes ninja build that edge to satisfy the check. |

## Native libraries - `[extern]`

| Variable | Type | Effect |
|---|---|---|
| `DAS_EXTERN_LIB_<ALIAS>` | path or `;`-separated candidates | Replaces the library of the `@extern_library` global `<alias>` (upper-cased: `DAS_EXTERN_LIB_LLVM` for dasLLVM's `llvm`). Read when the library first loads, so the bind names, the module cache and the JIT cache do not change with it; it also applies in a standalone exe. Empty means unset. |
| `DAS_DLL_PATH` | directories, `;`-separated on Windows, `:` elsewhere | Extra directories dasbind searches for a library named without a path, after `-dll-path` and before `<das root>/lib`. Read once. |

## Diagnostics

| Variable | Type | Effect |
|---|---|---|
| `DAS_GC_STAGE_REPORT` | flag | Report gc_node deltas per compilation stage - the first thing to reach for on a `GC APP LEAK` at exit. |
| `DAS_GC_BREAK_ON_ID` | number | Break when the gc_node with this id is allocated. Pair it with the id from a leak report. |
| `DAS_TRACE_MODULE_LOAD` | flag | Log every module as it loads, with its resolved path - the fastest way to see which of two same-named modules actually won - and one line per `.das_module` descriptor: replayed (with its time, shared-module load share and deferred count) or compiled, and why; a deferred module's load prints `require <name>: loading the deferred <class>` (`src/ast/ARCHITECTURE_MODULE_SCAN.md#module-scan-manifest`). |

## Ambient variables daslang reads but does not own

`NO_COLOR` and `TERM` gate ANSI output (`daslib/ansi_colors`). `TMPDIR`, `HOME`,
`XDG_CONFIG_HOME`, `APPDATA` and `LOCALAPPDATA` are used for scratch and config paths in the usual
platform way. On Windows, `OS`, `PROCESSOR_ARCHITECTURE` and `NUMBER_OF_PROCESSORS` are read for
platform detection. `MAKEFLAGS` (and `CARGO_MAKEFLAGS`, `MFLAGS`) carry a GNU make jobserver's
`--jobserver-auth`, whose pool a parallel compile joins (`src/misc/ARCHITECTURE_JOBSERVER.md`).
Setting any of these changes daslang's behaviour only as far as the platform convention implies.

## Adding one

A new environment variable is a support burden: it is invisible, it has no type, and it survives in
someone's shell long after they have forgotten setting it. Before adding one, check whether a
programmatic setter would do - most of daslang's knobs have both, and the API form is testable.

If a variable is genuinely warranted:

1. **Read it once**, at init or behind a one-time gate. `get_env_variable` calls `getenv` *and*
   allocates the result in the context heap, so a per-step read is both a lookup and a leak into the
   heap until the next reset. This is what `PERF027` exists to catch - see `skills/perf_lint.md`.
2. **Give it a default that means "unset"**, and make garbage fall back to that default rather than
   to zero. Plain `to_int` answers `0` on garbage, which silently reads as "explicitly zero".
3. **Document it in the same commit.** A knob that exists only in the source is a knob nobody can
   use and nobody can remove.

In `.das` code, `[EnvConfig]` (daslib/clargs, see `skills/daslang/references/cli-and-config.md`) gives all three for
the price of one struct field: the initializer is the typed default, garbage warns and keeps it,
the loader runs once, and the declaration carries the doc line. A module that grows more than a
knob or two graduates to a **registry module**: one file holding every `[EnvConfig]` declaration,
a GENERATED `ENVIRONMENT.md`, and a registry test that fails on any raw read outside it or on doc
drift. The scaffolding for all three is shared - `daslib/env_registry` carries the doc renderers,
the enforcement scanners, and the sanctioned dynamic-name readers (`env_is_set`/`env_value_of`);
worked examples: `dasllama/dasllama_env.das` and `daslib/jit_env.das`, each with the
matching REVIEW rule banning raw reads outside the registry.

On the C++ side every core read goes through an accessor declared in
`include/daScript/misc/env_cfg.h`, or in `src/misc/env_cfg.h` when only `src/misc` reads
it, rather than a `getenv` at the use site. The accessor is
`get_dasenv_` plus the variable in lowercase without its `DAS_` prefix (`DAS_GC_STAGE_REPORT` ->
`get_dasenv_gc_stage_report`); a variable daslang does not own keeps its own name (`COLUMNS` ->
`get_columns`). It returns the raw `const char *`, and leaves parsing and caching to the caller.
That keeps the name string in one place, and gives the PS targets - which have no environment at
all - a single point to return "unset" from.

Adding one: declare it in one of those headers and implement it in `src/misc/env_cfg.cpp` alongside the
others, one line each.

Writes go through `das_setenv` from the public `env_cfg.h`, a no-op on PS. Host configs may poison
`getenv`/`setenv`/`putenv` outside `src/misc/env_cfg.cpp` (dagor's CI config does), so a direct
call at a use site fails to compile.
