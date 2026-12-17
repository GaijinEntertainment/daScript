# src Architecture

`src/` is the daslang compiler and runtime. Each subfolder carries its own architecture
documents; this one holds what is true across them.

## Where a written static lives {#static-storage-homes}

A host compiles and runs on several threads. Each thread binds an environment
(`daScriptEnvironment`) - its own, or the one a worker shares with the thread that started it -
and nothing orders one thread's first call against another's. So an object with static storage
duration that code writes at run time has one of these homes:

- **A thread** - `thread_local` or `DAS_THREAD_LOCAL`, for state one thread's call sequence
  owns: the parallel JIT emit queue between its `begin` and its `run`, the JIT ABI check report
  a load fills and then prints, the arguments a `with_argv` block puts over the process command
  line.
- **An environment** - a field of `daScriptEnvironment`, or of a `Program`, `ModuleGroup`,
  `Module` or `Context` reached through it, for state one environment owns: the compile log
  and timings.
- **A value built once** - a `const` function-local static built by its own initializer: a
  setting read from an environment variable.
- **A guarded process object** - every read and write takes one named lock or goes through an
  atomic: the das root, the diagnostics sink, the process command line.

A static mutex or atomic is the guard itself and needs no other home. Run time starts after an
object's own initializer and after the constructors a linked object runs as it loads
(`das_aot_register`): those finish before a second thread can call in, so an object only they
write needs no home.

Ruled exceptions:

- `g_jobQue` (`builtin/module_builtin_jobque.cpp`) is written under `g_jobQueMutex`, and every
  read of it in that file takes no lock. A `with_job_que` block holds its own copy of the
  pointer, taken under the lock, so no other block's exit resets the queue while a job is
  dispatched from inside one. The reads sit on the dispatch path of every job, team dispatch
  included.
- `g_pending_dynamic_modules`, `g_registered_dynamic_modules` and `g_registered_native_paths`
  (`builtin/module_builtin_fio.cpp`), `g_nameless_manifests` and `g_shadowed_module_folders`
  (`ast/dyn_modules.cpp`) belong to the process, and the one module scan a process runs writes
  them.
- The fusion hook `g_fusionContextFn` (`ast/ast_module.cpp`) is written once, by
  `register_fusion` under `std::call_once`, when the host registers fusion before it compiles
  anything - `NEED_FUSION`, or the entry an LLVM-built exe runs first. A hook still null means
  the process has no fusion (`simulate/ARCHITECTURE.md`).
- The command-line flags of `misc/daslang_driver.cpp` are file statics that one parse of the
  process arguments writes, on the thread that runs `main`, before that thread compiles or
  starts anything.
- The process environment is the C runtime's object, not one of these homes. `misc/env_cfg.cpp`
  is the one file that touches it: `das_getenv`, `das_setenv` and `das_unsetenv` forward to the
  runtime's calls with no lock of their own, and `das_environ` returns the runtime's own array.

## The sites that read a `require` {#require-sites}

Two things have to agree across the sites that read a `require`.

The text. The grammars - the `require_module`, `require_module_name` and `optional_require_guard`
productions of `parser/ds2_parser.ypp`, and the `require_module` and `require_module_name`
productions of the gen-1 `parser/ds_parser.ypp` - and the source-text collector
`getAllRequireReq` (`ast/ast_parse.cpp`) each decide what a `require` line names.

The guard. The collector, the parser's `ast_requireGuardAvailable` (`parser/parser_impl.cpp`) and
the member walk `moduleGroupMemberAvailable` (`builtin/module_builtin_rtti.cpp`) each decide
whether a guarded require, or a guarded member of a `require [group]`, is taken.

The prerequisite walk collects requires from the source text before any parse, so a
disagreement is a module that is missing at run time:

- a spelling only the parser reads is a module the walk never compiles;
- a guard the collector and the parser decide differently is a require the parse takes with no
  module behind it;
- a group member the member walk takes but the require did not is a call into a module that is
  not there.

The gen-2 grammar takes a keyword as a path piece: `require_name_piece` lists every keyword token
of `parser/ds2_lexer.lpp` beside `NAME`, and that lexer returns `include` followed by `/` or `.`
as a name, so `require struct/x` and `require a/include/b` read as the collector reads them. The
`test_every_keyword_is_a_require_piece` test in `tests/module_tests/test_modules.das` reads the
keyword rules from the lexer, so a keyword added without its `require_name_piece` alternative
fails it.

One disagreement is ruled acceptable: the gen-1 lexer returns a keyword, a type name such as
`half16` among them, as its own token, which its `require_module_name` never takes, and both
lexers read `include` as the last piece of a path as the include directive. The gen-1 grammar rejects
`require half16` or `require x/byte32`, and `require a/include` reads the next word as an include
file name, while the collector, which reads any run of letters, digits, `_`, `.` and `/`, still
collects the path. Either way the compile stops with an error, so no module goes missing without
a message.
