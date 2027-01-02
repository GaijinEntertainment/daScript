# daslang SDK Instructions

## Overview

[daslang](https://daslang.io/) (formerly daScript) is a high-performance statically-typed programming language for games and real-time applications, standalone or embedded. Many C++ API names still use the old "daScript" spelling.

Design principles, the three-tier execution model (interpreter / AOT / JIT), macros-as-design-lens: `skills/project_overview.md`.

## Running Scripts

- **Run:** `bin/daslang path/to/script.das` (e.g. `bin/daslang examples/hello_world.das`)
- **Compile-only check:** `bin/daslang -compile-only script.das` - no simulation or execution. `-dry-run` also simulates (but does not execute).
- **AOT generation:** `bin/daslang -aot input.das output.cpp` - emit C++ stubs ahead-of-time; `-aot-macros` includes macros in the output.
- **JIT:** `bin/daslang -jit script.das` - compile to native before running, with the build's JIT: the LLVM one, else the x86-64 one of dasAsm on an x86-64 host; a build with neither fails the compile. `-jit-driver <file>` names the driver module instead. `bin/daslang -exe script.das -output out` JITs to a standalone executable at exactly `out` (implies `-dry-run`); without `-output` it is named after the script, in the current directory (`.exe` added on Windows).
- **AOT-linked execution:** a binary with AOT stubs linked in (`daslang_static-aot`, `test_aot`) links them against every run but `-exe`, `-lib`, `-debugger` and `-documentation`; a function without a stub interprets.
- **Script arguments:** everything after `--` is forwarded - `bin/daslang script.das -- arg1 arg2`. Parse with `daslib/clargs` (`skills/daslang/references/cli-and-config.md`).

### Project files (`.das_project`)

A `.das_project` file is a daslang script the compiler runs at startup to control module resolution, includes, and sandboxing: `bin/daslang -project path/to/project.das_project script.das`. It exports callbacks the compiler invokes during resolution:

| Callback | Purpose |
|---|---|
| `module_get(req, from)` | Required. Returns `(module_name, file_path, import_alias)` for a `require` |
| `include_get(inc, from)` | Resolve `#include` directives |
| `module_allowed(mod, filename)` | Whitelist which modules a file may `require` |
| `module_allowed_unsafe(mod, filename)` | Allow `unsafe` inside specific modules |
| `option_allowed(opt, from)` | Whitelist `options` directives |
| `annotation_allowed(ann, from)` | Whitelist annotations |

The compiler sets `DAS_PAK_ROOT` to the project directory before evaluating callbacks; project files can `include other.das_project` to compose. "Module not found" for modules outside `daslib/` or the script directory almost always means you need a `.das_project`.

### Tutorials

`tutorials/language/01_hello_world.das` through `58_logger.das` are an ordered tour of the language - start there when learning a feature; each is a runnable, commented `.das` file. Area- and module-specific tutorials sit alongside in `tutorials/<area>/` (macros, integration, sql, jsonrpc, opengl, and per-module dirs such as dasHV, dasAudio, dasPUGIXML, dasLLAMA).

### Debugging

- **Always check the exit code** after running `daslang` - a crash may produce no output at all, looking like silent success. PowerShell: `$LASTEXITCODE`; bash/zsh: `$?`. `0` = success.
- Exit code `-1073741819` / `0xC0000005` (Windows) or `139` / `134` (Linux/macOS) = native crash (Access Violation / SIGSEGV / SIGABRT). A crash with no error message means the bug is in native code (C++ bindings or smart-pointer misuse).
- **`error[50101]: AOT link failed on <fn>`** - the runtime computed a different semantic hash for `<fn>` than the AOT generator recorded, so the stub lookup misses. Almost always the `.das` source (or a daslib it pulls in) changed after the AOT C++ was emitted: regenerate with `bin/daslang -aot input.das output.cpp` and rebuild.
- **Don't truncate output** with `head`/`tail` - daslang stack traces clip easily. Capture in full, then `grep`.
- **`options log`** at the end of a `.das` file dumps the final post-compilation program text (constant folding, generic reification, macro expansion). **`options log_infer_passes`** dumps the per-pass infer pipeline instead (which generics got reified, when finalize ran, where lookups missed) - smaller and more targeted for template/generic reification bugs.

## Skill Files (REQUIRED)

Task-specific instructions are in skill files under `skills/`. Read the relevant skill file(s) before performing the corresponding task.

| Skill file | Read BEFORE... |
|---|---|
| `skills/project_overview.md` | First significant task - design philosophy, three execution tiers, macros-as-design-lens |
| `skills/design_philosophy.md` | The long-form **why** behind daslang - origins, trade-offs, the performance model |
| `skills/mcp_tools.md` | Full MCP tool table + live-API reference |
| `skills/das_formatting.md` | Creating or modifying any `.das` file |
| `skills/comment_style_hygiene.md` | Writing or reviewing comments, names, or local code shape in ANY language |
| `skills/cpp_integration.md` | Embedding daslang in C++; binding types/functions/enums; shipping without the compiler (`libDaScriptNano`, or a standalone context on the full runtime); calling daslang from C (`daslang -lib`) |
| `skills/daslib_modules.md` | Using `daslib/` modules (linq, json, regex, etc.) |
| `skills/das_macros.md` | Compile-time macros, AST manipulation, qmacro/quote, gc_node patterns |
| `skills/daspkg.md` | Creating `.das_package` manifests, daspkg commands |
| `skills/daslang/references/cli-and-config.md` | Writing daslang CLI tools - argv parsing via `daslib/clargs` |
| `skills/dynamic_modules.md` | `.das_module` descriptors, module resolution, `register_native_path` |
| `skills/external_module_debugging.md` | Iterating on a daslang module outside the SDK tree - run/lint/test from a standalone `daslang` or MCP; junctions + `project_root` |
| `skills/daslang_live.md` | `daslang-live` lifecycle, REST API, `[live_command]`, persistent state |
| `skills/imgui_application.md` | Building any dasImgui application - harness lifecycle, the headless arm, heap/GC ownership, touch/phone layout |
| `skills/imgui_migration.md` | Migrating v1 `imgui_boost` code to the v2 boost layer |
| `skills/imgui_ui_debugging.md` | Any dasImgui UI/interaction bug: reproduce -> observe in `imgui_snapshot` -> fix -> prove via snapshot + test. Never claim a UI fix from logic or a screenshot alone |
| `skills/daslang/references/json.md` | Reading/writing JSON (`sprint_json`/`sscan_json`, `JV`, manual `JsonValue?`) |
| `skills/xml.md` | XML via `dasPUGIXML`/`PUGIXML_boost` (RAII, builder, XPath, struct round-trip) |
| `skills/daslang/references/files-and-paths.md` | Any `.das` path/filename/filesystem op - must use `fio` helpers, never `rfind`/`slice` |
| `skills/writing_tests.md` | Writing tests with the bundled `dastest` framework - `[test(description = "...", timeout = N)]`, the assertion API |
| `skills/tdd_audit.md` | Auditing any diff for test coverage - the branch-test rule |
| `skills/dupe_audit.md` | Auditing a diff or a file set for duplicated or parameterizable code - the one-implementation rule; before claiming a helper is new |
| `skills/review_md.md` | Creating or editing any folder-scoped `REVIEW.md` checklist (its shared constitution is `REVIEW_COMMON.md` at the SDK root) |
| `skills/writing_benchmarks.md` | Writing/running benchmark `.das` files (`--bench`, `run`, `Asserter`) |
| `skills/memory_leak_detection.md` | Diagnosing leaks (`--das-profiler-leaks`, `--track-smart-ptr`, `GC APP LEAK`, `HandleRegistry`) |
| `skills/jobque_debugging.md` | Channel/LockBox/JobStatus/Stream/Feature leaks |
| `skills/daslang/references/queries.md` | Filter/map/sort/group/aggregate transforms - comprehension -> linq_boost -> plain `for`; avoid `daslib/functional` for new code |
| `skills/decs.md` | Programming with `daslib/decs` / `decs_boost` - entities, components, queries, `[decs_template]`, stages |
| `skills/daslang/references/strings.md` | Writing regular expressions in `.das` code |
| `skills/daslang/references/strings.md` | Any `.das` string operation - `find`/`replace`/`split`/parsing/`build_string`/`peek_data` |
| `skills/daslang/references/files-and-paths.md` | Writing or reviewing any glob/wildcard pattern handling - file selection, include/exclude masks, `*` / `?` / `**` / `[abc]` |
| `skills/sql.md` | Any SQL in `.das` - `daslib/sql_linq` + dasSQLITE/dasDuckDB/dasPostgreSQL, `[sql_table]`, `_sql(...)`, migrations |
| `skills/dashv.md` | Any `.das` that serves HTTP, streams SSE, makes outbound requests, or tests a server |
| `skills/strudel_port.md` | Porting strudel.cc patterns into `dasStrudel` |
| `skills/tune.md` | The `[tune]` kernel-tuning framework - `[tune_perm]`/`[tune_scope]`/`[tune_policy]`/`--tune`, sidecars, kernel families |
| `skills/profiler.md` | Runtime profiling and `--das-profiler-leaks` |
| `skills/linq_fold_patterns.md` | Which chain shapes `_fold(...)` recognizes |
| `skills/perf_lint.md` | Running the lint suite or suppressing a finding - **and before declaring any hot path off-limits to allocation**: `[hot_path]`/`[no_alloc]`/`[no_env]`/`[no_io]`, `[cold_path]`, `@scratch`, `@pool` |
| `skills/style_lint.md` | Suppressing a `STYLE*` finding (the per-module `options` knobs) or applying the STYLE037/038 suppress-vs-split policy |

Multiple skill files may apply to one task: embedding daslang and calling its standard library needs both `skills/cpp_integration.md` and `skills/daslib_modules.md`.

**`repo-only` marks paths that are not in this SDK.** The skills are shared with the daslang repository, so a few point at its own sources when explaining internals. Any such line - or the heading of a whole section of them - carries the token `repo-only`; skip those paths, they do not exist here. Everything unmarked resolves inside the SDK.

## daslang Language

Language, runtime and stdlib truth lives in **`skills/daslang/`** - `SKILL.md` plus thirteen
references (`types`, `functions`, `structs-and-classes`, `closures`, `memory`, `generics`,
`macros`, `modules-and-stdlib`, `strings`, `files-and-paths`, `json`, `queries`,
`cli-and-config`). Read the one that covers what you are about to write or review, before you
write it.

What follows is only what the bundle deliberately does not carry: the shapes that fail
silently, and this SDK's house style.

### Fails silently

Each of these compiles clean and then gives a wrong answer or corrupts memory, with no
diagnostic in any tier.

- **A continuation line starting `+` or `-` is its own statement**, and unary plus is pure, so
  the optimizer deletes it: `let x = a` <enter> `+ b` <enter> `+ c` leaves `x == a`. Always wrap a
  multi-line arithmetic RHS in `(...)`.
- **Stripping `const` in order to write.** The const type already licensed readonly /
  `noalias` / DCE, so the write vanishes in interp, JIT and AOT alike. Declare the parameter
  `var T?`; never `reinterpret` the const away.
- **`delete` on `array<T?>` frees the POINTEES**, not just the buffer. On borrowed pointers the
  interpreter reports `deleting <ptr>, which is not a chunk pointer`, while Release+JIT corrupts
  the heap silently and crashes later at an unrelated allocation. `clear()` the container first,
  or mark the field `@do_not_delete`. This is about das-heap `T`: a HANDLED (C++-bound) pointee -
  every `daslib/ast` node - is not a heap chunk, so the identical spelling frees only the buffer
  and reads as an ownership claim the language never honors. Which one you have decides whether
  dropping the `delete` leaks or whether keeping it corrupts.
- **A lambda copy aliases one capture frame** - deleting a container that holds two copies of
  the same lambda is a double free.
- **`:=` on a string copies the pointer** unless the source is a temp (`#`) string or the
  program declares `options multiple_contexts`. Across a context boundary that is a dangling
  read; the reliable copy is `clone_string(s)`.
- **`is` / `as` on handled and AST types is EXACT-type**: `expr is ExprField` is false when
  `expr` is an `ExprSafeField`, and `as` on the wrong type crashes. Enumerate every concrete
  type, or use a matcher.
- **`tab[k]` on a mutable table INSERTS on read.** Read with `tab?[k] ?? d`.
- **`to_int` / `to_float` return `0` on garbage** (`to_int("12abc")` is `12`). Anything from a
  user, a file, or the environment goes through `try_to_int` / `try_to_float`.
- **`<-` into a table slot ZEROES the source.** Registering one value under two keys takes a
  fresh clone per registration, not the same variable passed twice.
- **`new WithCtor(field = v)` skips the user constructor** - it is plain field-init, so
  inherited fields stay zero. Write `new WithCtor(args)` when the constructor must run.
- **Pushing an array's own element into it reads freed memory or the wrong element.** `push`,
  `push_clone` and `emplace` make room in the array first and read the value after, and an
  element passed by reference (a struct, a tuple, a variant, an array, a table) is a reference
  into the memory that changes: `a |> push_clone(a[0])` reads freed memory on the push that
  finds the array full, and `a |> push(a[1], 0)` reads the shifted element on every call.
  `resize_and_init` with the array's own element as the value does the same. Copy the element
  to a local first (move it, for `emplace`). LINT038 reports the direct spelling; an element
  reached through a reference local or a parameter is not traced.

### Code style - prefer idiomatic forms

| Don't write | Write instead | Why |
|---|---|---|
| `string(x.__rtti) == "ExprFoo"` | `x is ExprFoo` | `is` works directly on AST pointers |
| `get_ptr(x) == null` / `get_ptr(x).field` | `x == null` / `x.field` | AST pointers auto-dereference |
| `string(das_str) == "lit"`, `!empty(string(das_str))` | drop the `string(...)` cast | `das_string` compares with `string` directly; `empty()` works on it |
| `let v = string(x.name); $i(v)` / `var copy = val; $v(copy)` | `$i(x.name)` / `$v(val)` | qmacro tags accept `das_string`, `let` vars, loop vars directly |
| N qmacro arms differing only in the call target | `let fname = ...; qmacro($c(fname)(...))` | `$c(stringVar)` splices a function name. `_::$c(...)` is a parse error - drop `_::` |
| `if (true) { ... }` | `{ ... }` | bare blocks create lexical scope in gen2 |
| `var inscope r <- expr; return <- r` | `return <- expr` | |
| `unsafe { (reinterpret<ExprBlock?>(blk)).list }` / `unsafe(reinterpret<T?>(x))` | make param `var` + plain `x.list` | `var` param gives non-const field access without reinterpret |
| `if (cond) { return X }` (or `{ break }` / `{ continue }`) | `if (cond) return X` or postfix `return X if (cond)` | STYLE005 |
| `for (i in range(length(arr))) { ... arr[i] ... }` where `i` is used only as `arr[i]` | `for (c in arr) { ... c ... }` | PERF018 |
| `from_JV(v, type<int>, 13)` | `v ?? 13` | STYLE020 |
| per-key `insert("k1", JV(v1))` into `table<string; JsonValue?>` | `var args = JV((k1=v1, k2=v2))` | STYLE021 |
| `int(BfT.a) \| int(BfT.b)` (same bitfield, or enum with `operator \|`) | `int(BfT.a \| BfT.b)` | PERF019 |
| `int64(a)` where `a : int64` (any same-type workhorse cast) | `a` | PERF020 |
| `foo \|= BfT.m` / `foo &= ~BfT.m` (single named bit) | `foo.m = true` / `foo.m = false` | STYLE022 |
| `uint(bf & BfT.m) != 0u` / `int(bf & BfT.m) == 0` (single named bit) | `bf.m` / `!bf.m` | STYLE023 |
| `unsafe(x + y)` / `unsafe { ... }` where nothing inside requires unsafe | drop the wrap | STYLE024 |
| `unsafe { stmt1; stmt2; stmt_needing_unsafe }` (only ONE needs it) | `stmt1; stmt2; unsafe(<sub-expr>)` | STYLE025 |
| `unsafe { }` nested inside another `unsafe { }` | drop the inner wrap | STYLE026. Closure/lambda/generator bodies DO need their own wrap - the outer one does not propagate into them |
| `for (s in A) { B \|> push(s) }` / `push_clone(s)` (iter-var only) | `B \|> push_from(A)` / `push_clone_from(A)` | PERF022: reserves the combined capacity once |
| a for-loop that only pushes/inserts into a fresh-empty array/table | a comprehension: `var a <- [for (x in SRC); EXPR; where COND]` / `\{for (...); k => v; ...\}` | STYLE027. `emplace` loops stay loops - move semantics differ |
| >= 2 `insert`s / `t[k] = v` right after an empty table decl | a literal: `var t <- { k1 => v1, k2 => v2 }` (set: `{ k1, k2 }`) | STYLE031. Duplicate const keys: inserts overwrite, the literal is a compile error - don't rewrite those |
| `var w : array<T>; w \|> push_from(SRC)` (fresh-empty target) | `var w := SRC`; if then returned, `return clone_to_move(SRC)` | STYLE032 + PERF009. NOT `return <- src` - that would move out of the source |
| `var X = clone_expression(E); ... $e(X) ...` (only splice uses) | inline `$e(E)` at each splice site | PERF023: the template machinery clones every substitution already |
| hand-rolled `is X` / `as X` / null-guard ladders in macro code | `qmatch(...)` for source-syntax shapes; `match (e) { ExprField(...) => ... }` for node-class shapes | division of labor: `skills/das_macros.md` |
| `unsafe(reinterpret<T?>(unsafe(addr(x))))` (pointer target) | `unsafe(addr<T?>(x))` | STYLE034 |
| `b == T('(')` where `b` is a non-`int` numeric scalar | make `b : int`, compare `b == '('` | STYLE035: character literals are `int` |
| `float(2)` / `uint(3)` / `int64(5)` / `double(7)` - a cast of an integer literal | `2.0` / `3u` / `5l` / `7.0lf` | STYLE050 (`--fix` rewrites it); `int(1)` is PERF020 |
| `uint8(200)` - a `uint8` cast of an integer literal | `200u8` | STYLE051 (`--fix` rewrites it); its own code, so a project can turn it off |
| `dst := src` / `push_clone(src)` on a plain `string` | `dst = src` / `push(src)`; cross-context copy = `clone_string(src)` | LINT016: the clone spelling copies only the pointer |
| `int64(length(x))` / `uint64(capacity(x))` (also `count`, `find_index`, `fread`, `fwrite`) | `long_length(x)` / `long_capacity(x)` / ... | LINT017: the inner call returns `int` - 2^31 is hit before the cast |
| `int64(to_int(s))` / `uint64(to_uint(s))` - a 32-bit string parse under a 64-bit cast | `to_int64(s, false)` / `to_uint64(s, false)` (`strings`) | LINT017: the parse answers 0 for a value past 32 bits, so the cast asks for a range it cannot give |
| `int64(get_time_usec(t0))` | `get_time_nsec(t0) / 1000l` | LINT017: the microsecond clock is an `int` that wraps negative past 35 minutes |
| `memcpy(d, s, int(n))` / `arr \|> resize(int(n64))` with a 64-bit `n` | `memcpy(d, s, n)` / `resize(n64)` - the 64-bit overloads exist | LINT018 |
| `int64(length(a) * 4)` - a 32-bit product with a call among the factors | `long_length(a) * 4l` - the product wrapped before the cast | LINT024 |
| `range(int(n64))` / `urange(uint(u64))` | `range64(n64)` / `urange64(u64)` | LINT020. Vector components and `string` index stay 32-bit |
| a 64-bit local whose every use sits under `int(...)` | narrow once at the declaration, or lift the sinks to 64-bit | LINT021 |
| `def f(var why : string)` written on a path but never read | `var why : string&` - a by-value copy's write never reaches the caller | LINT023 |
| bare `resize(need)` on an input-scaled buffer (frames, pixels, vocab) | declare it `@exact_size`; then `reserve`/`ensure_capacity` before every `resize` (or size it through `reserve_resize`-style helpers) | PERF032 - the annotation is a lint contract; the guard panics only when the big input arrives |
| `-const` `-&` `-[]` `-#` `==const` `==&` on a **concrete** cast target | drop the contract | STYLE036: substitution contracts act only while a generic binds - inert on concrete targets |
| `slice(s, i, j)` / `chop(s, i, n)` in a loop over an outer string | `peek_data(s) $(d)` and slice the view | PERF031: each call re-strlens the whole source - O(n^2); every haystack op has a byte-view twin |

For path/filename ops use `fio` helpers (`base_name`/`dir_name`/`path_join`/...) - see `skills/daslang/references/files-and-paths.md`. Never hand-roll `rfind("/")` + slice: misses Windows separators.

**Inline literals over temp-var-and-push:** for a short array consumed in one expression write `stack([a, b, c])`, not `var xs : array<T>; xs |> emplace(a); xs |> emplace(b); stack(xs)`. Faster interpreted and easier to read; same for table literals and other bracketed constructors, while it stays readable.

**Minimize `unsafe`:** most `unsafe(reinterpret<T?>)` in macro code exists to strip `const` from raw-pointer field access - fix the root cause by making the function parameter `var`, so field access returns non-const pointers. Reserve `unsafe` for genuinely unsafe operations (pointer arithmetic, `reinterpret` across unrelated types).

**`print` is fine for application scripts.** In library and tool code prefer `to_log(LOG_INFO|LOG_WARNING|LOG_ERROR)` - same stdout, but level-tagged and filterable.

**Comment hygiene (.das): the folder's `.lint_config` decides.** Where `[format] force_clean_comments = true`, only the kept set survives a format - `//!` docs on a contract a caller must know, `// nolint:CODE` / `@nolint` suppressions carrying their one-line why, `//fmt:` directives, license comments, and the file's leading header block; the MCP `format_file` tool strips everything else, fail-closed. The key defaults to `false` - teaching code (tutorials, examples) declares that default explicitly - and wherever it is false the kept set still holds and every other comment answers to the deletion test instead: remove it and re-read; if the WHY goes dark, restore it, otherwise it was noise. The same `format_file` call is safe everywhere.

## SDK Directory Layout

- `bin/` - compiler and tool binaries: `daslang`, `daslang-live`, the supervisor `watchdog`, a copy of `daslang` under each shipped tool's name (`lint.exe`, `das-fmt.exe`, `daspkg.exe`, `dascov.exe`, `detect-dupe.exe`, `dastest.exe`, and `benchctl.exe` with the sqlite module - the `.exe` suffix on every platform; started under that name, daslang runs that tool) and shared-module / tree-sitter libraries on Windows. **Name trap:** `utils/gen1-to-gen2/` is the gen1->gen2 syntax *converter*, not a formatter; the formatter is `das-fmt` (MCP `format_file`, or `bin/daslang -tool das-fmt`)
- `lib/`, `include/daScript/` - libraries and C++ headers for embedding
- `daslib/` - standard library modules (.das)
- `modules/` - optional plugin modules (dasHV, dasGlfw, dasPUGIXML, dasSQLITE, dasAudio, dasLLVM, dasLLAMA, ...)
- `examples/`, `tutorials/` - example scripts; language, integration, and module tutorials
- `dastest/` - test framework (usable for testing your own code)
- `utils/tools/` - the tool list `bin/daslang -tool` prints
- `utils/mcp/`, `utils/dap/`, `utils/lsp/` - MCP, DAP-to-MCP, and LSP servers for AI coding assistants, each started as `bin/watchdog -tool mcp|dap|lsp` (`daslang-watchdog -tool ...` after a package-manager install)
- `utils/lint/` - lint runner: `bin/daslang -tool lint <files> --quiet`
- `utils/ast-verify/` - AST verifier gate: `bin/daslang -tool ast-verify --file <path>` (or `--changed`); exits non-zero on a finding, which `--ast-verify-batch` alone does not
- `utils/das-fmt/` - the formatter script (`dasfmt.das`, wraps `daslib/das_source_formatter`)
- `utils/gen1-to-gen2/` - v1 (indentation) -> gen2 (braces) syntax converter, run as `bin/daslang -tool gen1-to-gen2 <files>` (also the `convert_to_gen2` MCP tool)
- `utils/detect-dupe/` - cross-file duplicate-function detector (also the `export_corpus` / `detect_duplicates` MCP tools)
- `utils/find-dupe/` - Claude-based judge for detect-dupe reports (needs `ANTHROPIC_API_KEY`; also the `judge_duplicates`/`find_dupe` MCP tools)
- `utils/daspkg/`, `utils/dascov/` - package manager; code coverage
- `utils/aot/` - AOT generation driver (`bin/daslang -tool aot -aot <in.das> <out.cpp>`; `-ctx` emits a standalone context dir - the integration tutorial scaffolds invoke it)
- `utils/benchctl/` - benchmark result database + statistical comparison (needs the sqlite module)
- `utils/dasllama-server/` - OpenAI-compatible dasLLAMA inference server (JIT-only; `deploy-jit.ps1` builds a standalone bundle), and `cli.das` - dasllama-cli, the shell front end on the same facade: `bin/daslang -jit utils/dasllama-server/cli.das -- complete | chat | transcribe | speak | talk | embed | tokenize | bench | server-bench ...`
- `utils/dasllama-convert/` - offline GGUF -> `.dlim` model prep
- `utils/serverbench/` - benches that read a chat server through its ports: `bin/daslang utils/serverbench/model_bench.das -- --url <server>` (also `served_bench.das`, `load_bench.das`, the runner `model_bench_run.das`)
- `utils/watchdog/` - supervisor for long-running daslang programs: the static `bin/watchdog --cwd <program-dir>` (no compiler, no shared module, no lock on the files a deploy replaces), or `bin/daslang -tool watchdog --cwd <program-dir>` under the interpreter
- `utils/jobque-timeline/` - per-lane jobque trace viewer (ImGui)
- `utils/vscode-daslang-test/` - VSCode Test Explorer extension for dastest (source; build per its README)
- `utils/zed-daslang/` - Zed extension: the `.das` file type, the grammar built from a pinned daScript revision, highlighting (install as a dev extension)
- `tree-sitter-daslang/` - tree-sitter grammar, shared library, highlighting queries (`sgconfig.yml` at the SDK root wires ast-grep to it)

**Each tool `bin/daslang -tool` lists runs as `bin/daslang -tool <name> [args]`** - `utils/<name>/main.das`, das-fmt `utils/das-fmt/dasfmt.das`, dastest `dastest/dastest.das`; `bin/daslang -tool` lists them. Run a tool from your project's directory: it takes that directory as its project root, so the modules installed there resolve; `-project_root <dir>` or `-project <file>` before `-tool` names another.

## Package Manager (daspkg)

`bin/daslang -tool daspkg <command> [args]` (`daspkg <command>` after a package-manager install) - installs daslang packages from GitHub or local paths, resolves dependencies, builds native modules. Commands: `install <source>`, `update [name]`, `upgrade`, `remove <name>`, `list`, `search <query>`, `check`, `cleanup`, `doctor`, `build [--global]`, `release`. Packages land in `modules/<RepoName>/`; lock file `daspkg.lock`. Full flags and the `.das_package` manifest format: `skills/daspkg.md`.

## MCP Server (AI Tool Integration)

`utils/mcp/` is a [Model Context Protocol](https://modelcontextprotocol.io/) server exposing compiler diagnostics and program introspection to AI coding assistants (stdio transport, no extra build dependencies). **Prefer MCP tools** over manual compilation and grep - `grep_usage` is parse-aware (tree-sitter), `find_references` resolves cross-module symbols, and `live_*` tools talk to `daslang-live` directly instead of curl. Full tool table (including `detect_duplicates`/`judge_duplicates`/`find_dupe`), live-API caveats, and `.mcp.json` configuration: **`skills/mcp_tools.md`**.

## LSP Server (Push Diagnostics + Navigation)

`utils/lsp/` is a language server for `.das`: the compiler and lint report after **every** edit with no explicit tool call, plus definition / references / hover / document & workspace symbols / call hierarchy / go-to-implementation. It is opt-in (every validate spawns a compiler child after an edit): `claude --plugin-dir <sdk-root>/utils/lsp/plugin`. Configuration (compiler override, `project_root` for native modules, `.das_project`): `utils/lsp/README.md`.
