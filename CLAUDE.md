# daslang Project Instructions

## Engineering judgment

Engineering time, wall-clock time, and inference tokens are finite
resources. Minimize the total cost of delivering a correct change.

- Every verification must answer a specific unresolved question.
- Reuse existing verification results unless subsequent changes
  invalidate them.
- Never validate intermediate rebase states. Regenerate derived
  artifacts once on the final tree.
- Use existing deterministic tooling for discovery, selection,
  and orchestration. Do not substitute approximate implementations.
- Before expanding work, consider its expected cost and benefit.
- Do not manufacture additional requirements out of caution.
- Apply these principles to all delegated work.

## Project Overview

This is the [daslang](https://daslang.io/) programming language repository (GaijinEntertainment/daScript) - a high-performance statically-typed scripting language for games and real-time applications. The repository and many C++ API names still use the old "daScript" spelling.

Design principles, the three-tier execution model, macros-as-design-lens: `skills/project_overview.md`. The long-form rationale is `skills/design_philosophy.md` - also the single source `doc/source/reference/design_philosophy.rst` includes for daslang.io, so edit the `.md`, never a copy.

## Build & Run

CMake, on Windows / Linux / macOS / iOS / Android / WASM (CI runs the full matrix). `cmake --build build --config Release -j 64`, then `bin/Release/daslang script.das` (Windows MSVC layout) or `build/daslang ...` (single-config Make/Ninja). Builds are slow (15-25 min clean, 2-10 min incremental) - start a long `cmake --build` in the background with its output in a log file, read the log after 1 minute and then at least every 5 minutes; "no output" is not failure, and a build is never killed for being quiet.

Per-platform generator commands, build flags, AOT debugging, exit-code meanings, runtime crash diagnostics: **`skills/internal/build_and_debug.md`**.

**Build all of your own modules.** A session runs its tree's binary with shared_modules built from THAT tree - never `-load_module` another checkout's build. A module compiled against different daScript headers loads cleanly, passes tests, and is still subtly wrong: ABI drift surfaces as behavior or performance skew rather than a crash, poisoning every measurement made through it. External-module repos (dasImguiNodeEditor etc.) get a detached worktree under `<tree>/modules/<name>` with `_build` configured `-DDASLANG_DIR=<tree>`.

## Workspace Hygiene

Delete files created for diagnostics, staging, and one-off tests before handing work back - temporary release trees, formatter backups, extracted audio, generated `__pycache__`, ad-hoc stdout/stderr logs. Keep intentional application logs, databases, configs, rollback bundles, and user-owned artifacts. In deployed application directories, do not leave unrelated diagnostic files beside the program.

## The document system

The document types split one grammar, each with a repo-root contract:

- **`REVIEW.md`** (per folder) - bans and duties binding a diff, applied at REVIEW time via
  the folder walk. Contract: `REVIEW_COMMON.md`.
- **`ARCHITECTURE.md`** (per folder) - present-tense statements: how the system is and why.
  Contract: `ARCHITECTURE_COMMON.md`. **Read the folder's architecture doc BEFORE writing
  code there** - charters say which file owns what, mechanisms say why shapes win, and the
  exception ledger says what is already ruled. Facts formerly carried by comments live here.

The repo root `ARCHITECTURE.md` states what is true of the tree as a whole. Where each
document type may live, what never installs, and what LINT026, LINT027 and LINT036 fail are in
`ARCHITECTURE.md#document-system` - read it before adding, moving or splitting a `.md`.

**Planned work is a row in the module-root ledger. Never write a plan-shaped document or a
past-tense record into the tree, and never cite one from a file in the tree** - git and the
author's own out-of-tree notes keep them. A rule document whose ledger sits outside its own
folder names it in its opening (`REVIEW_COMMON.md`).

**A shipped tree whose `.das` gains `[arch]` citations registers on `DAS_ARCH_EXTRACT_SPECS`
beside its install rules, in the same change** - the SDK installs a generated excerpt of each
cited document only for a registered tree.

The mood test routes misplaced text: must/never binding a diff -> REVIEW.md; present-tense
fact -> ARCHITECTURE.md; dated or past-tense -> deleted, git keeps it.

**Before editing a function annotated `[arch(at="<doc>.md#<anchor>")]`, or C++ under a
`// <doc>.md#<anchor>` pointer, read the section it cites** - open the document at the anchor.
MCP `arch_of` locates every citation a file makes (`file:line symbol -> doc:first-last #anchor`,
both spellings) and `arch_sites` lists a document's anchors with their line ranges and citers,
dead anchors and dangling citations included. Citation spelling, path resolution, and failure
reasons: `skills/mcp_tools.md`.

**An architecture-doc section heading carries a `{#anchor}`, every citation - `[arch(at=...)]`
in code, `// <doc>.md#<anchor>` in C++, `<doc>.md#<anchor>` in a rule document or ledger - names
that anchor, and every anchor is cited.** LINT026 is the gate. An `[arch]` citation replaces the
comment that would have restated the section: the mechanism lives in the document, the code
names it.

**In any document a section is named, never numbered, and a pointer to a section, a row, an item
or a step names it or its `{#anchor}`, never its number.** A number shifts with every insert and
ends up pointing at something else; a procedure's steps run in the order they stand. LINT036
fails the shapes a lint can decide in a `.md`: a heading that starts with a section number or a
Step / Part N label, and `sec.N` or a `.md` name followed by a row, item or step number.

**A `REVIEW*.md` or `ARCHITECTURE*.md` past 300 lines, wherever it sits, splits into companions** -
`ARCHITECTURE_<CONCERN>.md` for an architecture doc, a `REVIEW_<KIND>.md` the parent
checklist's opening routes to for a checklist. LINT027 is the gate; the `archivist` agent
does the architecture-doc splits.

## GitHub Operations

Use GitHub MCP tools (`mcp__github__*`) for all GitHub operations (PRs, issues, reads) - they avoid shell escaping entirely. Fallback when unavailable: `gh` CLI with `--body-file` for any text containing backticks (shell escape characters in every supported shell).

## MCP-first search

Before reaching for `Bash`/`Grep`/`Read` to find a symbol or trace usages in this repo, call the daslang MCP tool that answers the question. The tools are deferred - two calls: `ToolSearch select:mcp__daslang__<tool>` -> invoke.

| Question | Tool |
|---|---|
| Does the stdlib already do this? (before writing ANY helper) | `discover` - a few intent words over the generated digest of every module's public symbols |
| Where is symbol X defined? (`.das`) | `find_symbol` - pass `with_cpp_source=true` for builtins / handled types to bridge daslang->C++ in one call |
| Where is symbol X defined? (`.cpp`) | `cpp_find_symbol` |
| Where is X used? (`.das`) | `grep_usage` |
| Where is X used? (`.cpp`) | `cpp_grep_usage` |
| What's in this file? | `outline` (`.das`) / `cpp_outline` (`.cpp`) |
| Goto definition at cursor | `goto_definition` (`.das`) / `cpp_goto_definition` (`.cpp`) |
| All references to X (`.das`) | `find_references` |

Same for lint/format (`mcp__daslang__lint` / `format_file`, not shell `bin/daslang`) and for GitHub (above). A finding that carries a fix is applied with MCP `lint` `fix: 'true'` - the runner's `--fix`, which `bin/daslang utils/lint/main.das -- <files> --fix` also runs (`--enable CODE` sweeps one rule) - review the diff, since a fix only proves the file still compiles. Fall back to `Bash`/`Grep`/`Read` only when the MCP tool errors or the question is genuinely outside MCP coverage (RST prose, CMake, Python tooling).

**Cross-tree guard:** MCP results and LSP diagnostics prepend a `CROSS-TREE WARNING` when you query a file **outside the server's own tree** - that answer used the *wrong* tree's module sources AND that binary's compiled-in C++ bindings, so it is likely stale (missing symbols, outdated signatures). Don't trust it: run the session *inside* the worktree. A main-tree-rooted session can never give correct diagnostics for a worktree file.

## Skill Files (REQUIRED)

Task-specific instructions are split into skill files under `skills/`. You MUST read the relevant skill file(s) before performing the corresponding task.

| Skill file | Read BEFORE... |
|---|---|
| `skills/project_overview.md` | First significant task - design philosophy, three execution tiers, macros-as-design-lens |
| `skills/internal/build_and_debug.md` | Build flags, AOT build commands, exit-code/crash diagnosis, `options log_infer_passes`, the front-end AST module cache (`.cache/daslang/module_cache/`, `-no-module-cache`) |
| `skills/mcp_tools.md` | Full MCP tool table + live-API reference; writing or following an `[arch(at=...)]` citation |
| `skills/das_formatting.md` | Creating or modifying any `.das` file |
| `skills/comment_style_hygiene.md` | Writing or reviewing comments, names, or local code shape in ANY language |
| `skills/writing_tests.md` | Writing or editing any dastest test - `[test(description = "...", timeout = N, standalone = "why")]`, the assertion API |
| `skills/internal/tests_in_repo.md` | Adding/moving tests **in this repo** - WHERE a new `[test]` goes (its topic's file, else the folder's `uncategorized.das`; never a new file), the description every test carries, `tests/REVIEW.das` as the gate, AOT registration, the `.das_test` gating filter, deep-engine model tests, the `tests/spirv` emitter suite's local `spirv-val` run |
| `skills/internal/writing_cpp_tests.md` | Writing or editing C++ tests under `tests-cpp/` |
| `skills/internal/dasllama_testing.md` | Planning the test runs of a dasLLAMA PR - what an intermediate PR of an arc runs (the scope report) and what the arc's final PR runs (everything) |
| `skills/internal/documentation_rst.md` | Editing RST in `doc/source/`, `//!` doc-comments in `daslib/*.das`, tutorial RST pages |
| `skills/internal/tutorials.md` | Anything that looks like a tutorial - they live under `/tutorials/<area>/`, NEVER `modules/<X>/tutorial/` |
| `skills/internal/tutorial_prose.md` | WRITING or revising general-reader doc/tutorial prose (`documentation_rst.md` is mechanics, this is the words) |
| `skills/cpp_integration.md` | Embedding daslang in C++; binding types/functions/enums; shipping without the compiler (`libDaScriptNano`, or a standalone context on the full runtime); calling daslang from C (`daslang -lib`) |
| `skills/internal/cpp_codebase_notes.md` | Working on daslang's own C++ - where inference/builtins/errors/parser live, AST function flags |
| `skills/internal/clang_bind_build.md` | Enabling `dasClangBind` / bumping the libclang SDK / running any `bind_*.das` self-binder |
| `skills/daslib_modules.md` | Working with `daslib/` modules or extending the stdlib |
| `skills/das_macros.md` | Compile-time macros, AST manipulation, qmacro/quote, gc_node patterns |
| `skills/internal/daslang_internals.md` | How the compiler implements something no user-facing doc covers - collect banner, `/*option*/` marker, mangling defects |
| `skills/writing_benchmarks.md` | Writing/running benchmark `.das` files (`--bench`, `run`, `Asserter`) |
| `skills/internal/benchmarks_in_repo.md` | Adding or moving a file under `benchmarks/` |
| `skills/daspkg.md` | Running daspkg commands, `.das_package` manifests |
| `skills/dynamic_modules.md` | `.das_module` descriptors, `register_native_path`, module resolution |
| `skills/internal/dynamic_modules_plumbing.md` | Adding a module under this repo's `modules/` tree - module resolution rows, the `ADD_MODULE_*` CMake macros |
| `skills/external_module_debugging.md` | Working on an external daslang module locally - run/lint/test before push-to-CI; junctions + `project_root` |
| `skills/internal/install_instructions.md` | Updating `install/CLAUDE.md` or `install/skills/` for the shipped SDK |
| `skills/internal/skill_taxonomy.md` | Deciding where a skill lives and whether it ships |
| `skills/internal/writing_skills.md` | Adding a `skills/*.md` file, moving content between skills, or reviewing a skill change |
| `skills/internal/aot_testing.md` | AOT test files, `test_aot` binary, `Module::aotRequire()`, AOT hash mismatches |
| `skills/tune.md` | The `[tune]` kernel-tuning framework - `[tune_perm]`/`[tune_scope]`/`[tune_policy]`/`--tune`, sidecars, kernel families |
| `skills/internal/tune_internals.md` | Maintaining `daslib/tune.das` itself |
| `skills/internal/visitor_gen_bind.md` | Adding `Visitor` virtual methods / `canVisit*` gates / `gen_bind.das` regen |
| `skills/daslang_live.md` | `daslang-live`, live-reload lifecycle, `[live_command]`, `[before_reload]`/`[after_reload]` |
| `skills/internal/daslang_lsp.md` | Working on `utils/lsp/` (the LSP server) - locked architecture, coordinate conventions, protocol tests |
| `skills/imgui_ui_debugging.md` | **CRITICAL UI SKILL** - ANY dasImgui UI/interaction bug: reproduce -> observe in `imgui_snapshot` -> fix -> prove via snapshot + test. Never claim a UI fix from logic or a screenshot alone |
| `skills/imgui_application.md` | Building any dasImgui application - harness lifecycle, the headless arm, heap/GC ownership, touch/phone layout |
| `skills/imgui_migration.md` | Migrating v1 `imgui_boost` code to the v2 boost layer (`imgui_lint` IMGUI002 points here) |
| `skills/internal/imgui_playwright.md` | Writing/editing `modules/dasImgui/tests` playwright tests |
| `skills/internal/imgui_recording.md` | Recording tutorial videos - `record_*.das` drivers, prepare -> record -> convert, `docs-assets` upload |
| `skills/internal/vulkan_recording.md` | Recording dasVulkan tutorial videos (`modules/dasVulkan/tutorials/*/recording/`) |
| `skills/internal/environment_variables.md` | Reading or ADDING any environment variable |
| `skills/perf_lint.md` | Running the lint suite or suppressing a finding - **and before declaring any hot path off-limits to allocation**: `[hot_path]`/`[no_alloc]`/`[no_env]`/`[no_io]`, `[cold_path]`, `@scratch`, `@pool` |
| `skills/style_lint.md` | Suppressing a `STYLE*` finding (the per-module `options` knobs) or applying the STYLE037/038 suppress-vs-split policy |
| `skills/internal/perf_lint_authoring.md` | Adding or changing a rule in `daslib/perf_lint.das` |
| `skills/internal/style_lint_authoring.md` | Adding or changing a rule in `daslib/style_lint.das` |
| `skills/daslang/references/strings.md` | Any `.das` string operation - `find`/`replace`/`split`/parsing/`build_string`/`peek_data` |
| `skills/daslang/references/strings.md` | Writing regular expressions in `.das` code |
| `skills/daslang/references/files-and-paths.md` | Writing or reviewing any glob/wildcard pattern handling - file selection, include/exclude masks, pattern-match-on-paths (`*` / `?` / `**` / `[abc]`) |
| `skills/internal/version_update.md` | Bumping the daslang version number |
| `skills/internal/doc_sweep.md` | The each-release authored-RST doc sweep, `.. das-doc:` markers, extending `utils/internal/doc-verify/` |
| `skills/jobque_debugging.md` | Channel/LockBox/JobStatus/Feature leaks (`--track-job-status`, `DumpJobQueLeaks`) |
| `skills/memory_leak_detection.md` | Any leak report at exit - index of the six leak-detection mechanisms and which to reach for |
| `skills/internal/make_pr.md` | Creating a pull request (lint, test, AOT, format checklist) |
| `skills/internal/review_round.md` | Running the multi-agent deep review of a branch/diff (pre-PR, or any "review this") |
| `skills/internal/woodpecker.md` | Running the external codex reviewer on a branch/diff - every `make_pr` arc gets a round |
| `skills/review_md.md` | Creating or editing any module `REVIEW.md`, or reviewing a diff to one |
| `skills/tdd_audit.md` | Auditing any diff for test coverage - the branch-test rule |
| `skills/dupe_audit.md` | Auditing a diff or a file set for duplicated or parameterizable code - the one-implementation rule; before claiming a helper is new; before opening EVERY big PR (the `check_duplicates` target) |
| `skills/internal/preflight.md` | Pushing a non-trivial branch or reproducing a red CI lane - each lane's local mirror command |
| `skills/internal/abi_break_sweep.md` | Changing public C++ API, AST node layout, or daslib generic signatures external module repos compile against |
| `skills/internal/wsl_ci_repro.md` | Reproducing a Linux-only CI failure in the WSL CI-mirror distro |
| `skills/internal/babysit.md` | Babysitting an open PR through CI failures and review feedback (the post-open loop) |
| `skills/internal/review_triage.md` | Triaging ANY review comment on a PR (bot or human) |
| `skills/strudel_port.md` | Porting strudel.cc patterns into daslang |
| `skills/daslang/references/cli-and-config.md` | Writing or editing any tool that parses command-line flags - argv parsing via `daslib/clargs` |
| `skills/daslang/references/json.md` | Reading/writing JSON in `.das` code (`sprint_json`/`sscan_json`, `JV`, manual `JsonValue?`) |
| `skills/xml.md` | XML via `dasPUGIXML`/`PUGIXML_boost` (RAII parsing, builder, XPath, struct round-trip) |
| `skills/sql.md` | Any SQL in `.das` - `daslib/sql_linq` + dasSQLITE/dasDuckDB/dasPostgreSQL, `[sql_table]`, `_sql(...)`, migrations |
| `skills/dashv.md` | Any `.das` that serves HTTP, streams SSE, makes outbound requests, or tests a server |
| `skills/daslang/references/files-and-paths.md` | Any `.das` path/filename/filesystem op - must use `fio` helpers, never `rfind`/`slice` |
| `skills/internal/detect_dupe.md` | Duplicate-function detection (MCP `export_corpus`/`detect_duplicates`, CLI `utils/detect-dupe/`) |
| `skills/internal/detect_dupe_reference.md` | detect-dupe reference - flags, canonical form, modes, export/import |
| `skills/linq_fold_patterns.md` | Which chain shapes `_fold(...)` recognizes |
| `skills/profiler.md` | Runtime profiling and `--das-profiler-leaks` |
| `skills/internal/find_dupe.md` | AI-judging a detect-dupe report via Claude (MCP `judge_duplicates`/`find_dupe`); cost guardrails `--dry-run` / `--max-clusters` |
| `skills/daslang/references/queries.md` | Filter/map/sort/group/aggregate transforms - comprehension -> linq_boost -> plain `for`; avoid `daslib/functional` for new code |
| `skills/decs.md` | Programming with `daslib/decs` / `decs_boost` - entities, components, queries, `[decs_template]`, stages |
| `skills/internal/aot_hash_desync_debugging.md` | `error[50101]: AOT link failed` - semantic-hash desync diagnostics |
| `modules/dasLLVM/CLAUDE.md` | Any work under `modules/dasLLVM/` - building IR in the emitter goes through `daslib/ir_dsl.das`, never multi-line raw LLVM C API calls |
| `modules/dasLLAMA/CLAUDE.md` | Any work under `modules/dasLLAMA/`, and RUNNING its tests - the run guide (which run after an edit, the skip of unchanged files, the knobs that cut a box's compile, the fleet), the module's HOW_TO series (`HOW_TO_ADD_A_FORMAT.md` for a new weight format) and its architecture/review set |
| `modules/dasLLAMA_LLM/CLAUDE.md` | Any work under `modules/dasLLAMA_LLM/`, and RUNNING its tests - which home's batch a change runs |

Multiple skill files may apply to one task: creating a new daslib module needs `skills/das_formatting.md`, `skills/daslib_modules.md`, and possibly `skills/internal/documentation_rst.md`.

**Formatter reminder:** format `.das` files with the MCP `format_file` tool (it calls `daslib/das_source_formatter`). NOT `utils/gen1-to-gen2/` - that is the v1->gen2 syntax converter, not a formatter.

### Updating Instructions with New Knowledge

New knowledge about daslang syntax, semantics, or conventions - from compiler errors, user corrections, or experimentation - goes into **this file**, or into the relevant `skills/*.md` when it belongs to a skill area.

**Lint opportunities are reportable findings - don't hold back.** When a bug, review note, or probe reveals a pattern a mechanical check could catch (especially one that has bitten more than once), SAY SO in the end-of-turn summary and propose the rule to Boris; the suite keeps paying for itself precisely because rules keep getting added. Two landing places: a pattern one folder owns (a module's kernel classes, a test-folder discipline, a fixture-sync invariant) lands as a `REVIEW.das` gate in that folder - folder-local lint, and gate code worth writing shareably; a language- or repo-wide pattern lands in `daslib/*_lint.das` (authoring: `skills/internal/perf_lint_authoring.md` / `skills/internal/style_lint_authoring.md`). Either way the finding's error text must stand on its own - no per-rule doc catalog exists.

**Syntax and factual corrections are fix-in-place, always.** A compiler error, probe, or user correction showing a claim in CLAUDE.md or `skills/*.md` is wrong, incomplete, or stale gets fixed in the same session and flagged in the end-of-turn summary - never deferred to a proposal. Verify first: grammar truth is `src/parser/ds2_parser.ypp`, behavior truth is a probe-compile with the current binary.

**A version stamp's comment carries the CURRENT entry only.** `getVersion()`
(`include/daScript/ast/ast_serializer.h`), `LLVM_JIT_CODEGEN_VERSION`
(`modules/dasLLVM/daslib/llvm_jit_plan.das`), and every other bumped version number are read to
answer one question - what does this build write - so a bump REPLACES the old note, never nests it
in a parenthesis. The reasons behind earlier numbers are history: git has them, and a reader
chasing one reads the commit that bumped it. A comment that grows a chain of nested parentheses is
the defect, however true each clause is.

**Rule files carry rules, not history.** CLAUDE.md files, `skills/*.md`, and per-module rule docs state the CURRENT contract only - no incident anecdotes, PR/issue numbers, dated rulings, or "as of" entries. When a rule changes, replace the old text outright and state the timeless WHY; history lives in git and in the author's out-of-tree notes, so a motivating incident is not written into the tree. A syntax/behavior claim is still probe-verified before it lands, but the verification date is history too: never write an inline `(probe-verified <date>)` tag. These files load into context and are read by weaker models, so every token must carry meaning.

**Every REVIEW.md reviews itself.** A discovered checklist is itself audited under the self-review rule, not just applied - its own defects are findings, fixed in the same batch. The contract all checklists share lives ONCE in `REVIEW_COMMON.md` at the repo root; checklists point at it and never restate it (`skills/review_md.md`). The rule-document audit is capped at two dragon passes per document per round - one over the batch, one cold re-read whose serious findings close the round without a third read: prose can be improved endlessly, and the doc gates are the floor. Per-PR discovery, the `REVIEW.das` gates, and the auditor-agent topology: `skills/internal/make_pr.md`, the REVIEW audit row and its agent-topology section.

**Doc improvements at stopping points.** Propose-first applies only to restructuring, removing existing guidance, **or proposing a new skill file for a recurring pattern no existing skill covers**. Structural diffs get review; factual drift must be self-healing, not queued behind it.

### Writing a new skill

Read `skills/internal/writing_skills.md` first - it carries the full checklist. The three that matter most:

1. **The folder IS the audience decision.** `skills/*.md` ships with the SDK - where `src/`, `tests/`, `benchmarks/`, `doc/source/` and the `modules/*/src` sources **do not exist**; `skills/internal/` never ships; `skills/daslang/` is the standalone language skill. Decide before writing (`skills/internal/skill_taxonomy.md`); a file mixing SDK-usable content with repo plumbing serves neither audience.
2. **Never fix an audience mismatch by shipping `src/` or `tests/`** - mark the line (or its heading, covering a whole section) `repo-only` instead. `python3 ci/check_shipped_skills.py <bundle>` enforces this per-PR via `ci/smoke_test_bundle.sh`, along with `bin/Release/...` paths, `daslang.exe` invocations, machine-local paths, dead relative links, references to skills the bundle doesn't carry, and `skills/daslang/` purity (no marker escape there).
3. **Register it.** Every skill gets a row in the top-level `CLAUDE.md` table; a shipped skill additionally gets one in `install/CLAUDE.md` (the gate fails the bundle without it). A skill with no trigger row is a skill nobody opens.

## daslang Language

Language, runtime and stdlib truth lives in **`skills/daslang/`** - `SKILL.md` plus the
reference files under `skills/daslang/references/`. Read the one that covers what you are
about to write or review, before you write it. Compiler internals no user-facing doc carries - the container collect banner, the
`/*option*/` policy marker, known mangling defects - are in `skills/internal/daslang_internals.md`.

What follows is only what the bundle deliberately does not carry: the shapes that fail
silently, and this repo's house policy.

### Fails silently

Each of these compiles clean and then gives a wrong answer or corrupts memory, with no
diagnostic in any tier.

- **A continuation line starting `+` or `-` is its own statement**, and unary plus is pure, so
  the optimizer deletes it: `let x = a` <enter> `+ b` <enter> `+ c` leaves `x == a`. Always wrap a
  multi-line arithmetic RHS in `(...)`.
- **Stripping `const` in order to write.** The type is what the optimizer reads: a const
  pointer or reference parameter is read-only memory to it, and a write routed through
  `intptr` and back is invisible to the compiler's write marks and the JIT's read-only guard.
  LINT031 rejects the shape. Declare the parameter `var T?`; never `reinterpret` the const away.
- **`delete` on `array<T?>` frees the POINTEES**, not just the buffer. On borrowed pointers the
  interpreter reports `deleting <ptr>, which is not a chunk pointer`, while Release+JIT corrupts
  the heap silently and crashes later at an unrelated allocation. `clear()` the container first,
  or mark the field `@do_not_delete`. This is about das-heap `T`: a HANDLED (C++-bound) pointee -
  every `daslib/ast` node - is not a heap chunk, so the identical spelling frees only the buffer
  and reads as an ownership claim the language never honors. Which one you have decides whether
  dropping the `delete` leaks or whether keeping it corrupts.
- **A lambda copy aliases one capture frame** - deleting a container that holds two copies of
  the same lambda is a double free.
- **Inside `unsafe`, a lambda that names a non-copyable local without capturing it MOVES it
  in**: the local is empty once the lambda is made, and whatever the lambda collects never
  comes back. Outside `unsafe` the same code is error 31003. Capture it by reference:
  `@capture(& rows)() { ... }`.
- **`defer` does not run when its scope leaves by `panic`.** State a scope sets and restores in
  a `defer` stays set once anything inside panics, and the next test or request runs under it.
  Restore in `try` / `recover`, never in `defer` alone.
- **A `panic` inside a table's `get` block or a `for` over it leaves the table locked for
  good**: every later insert or erase on it panics on the lock, far from the cause. Decide
  inside the block, leave it, then panic.
- **`:=` on a string copies the pointer** unless the source is a temp (`#`) string or the
  program declares `options multiple_contexts`. Across a context boundary that is a dangling
  read; the reliable copy is `clone_string(s)`.
- **`is` / `as` on handled and AST types is EXACT-type**: `expr is ExprField` is false when
  `expr` is an `ExprSafeField`, and `as` on the wrong type crashes. Enumerate every concrete
  type, or use a matcher.
- **`tab[k]` on a mutable table INSERTS on read.** Read with `tab?[k] ?? d`.
- **`to_int` / `to_float` return `0` on garbage** (`to_int("12abc")` is `12`), and `to_int` /
  `to_uint` also return `0` for a value that overflows 32 bits. Anything from a user, a file, or
  the environment goes through `try_to_int` / `try_to_float` - they live in
  `daslib/strings_convert` (`require` it; the `strings` module has no `try_*` form) and return
  `Result<T; ConversionError>`, so an out-of-range parse is distinguishable from a valid `0`.
- **`<-` into a table slot ZEROES the source.** Registering one value under two keys takes a
  fresh clone per registration, not the same variable passed twice.
- **`new WithCtor(field = v)` skips the user constructor** - it is plain field-init, so
  inherited fields stay zero. Write `new WithCtor(args)` when the constructor must run.
- **A string captured into a lambda another thread runs is a pointer into the capturing
  context's heap** - the capturing thread reuses that memory on its own schedule, and the
  worker reads whatever sits there by the time it runs. Cross it as a field of an archived
  record on a `daslib/jobque_boost` `Stream?` - `push_archive` on one side, `pop_archive` on
  the other, which copies the bytes into the reader's context; a bare `string` payload does not
  compile. The string never rides in the `@capture` list - the `Stream?` does.
- **The order a call's arguments are evaluated in is not defined**, and it differs between
  tiers - `f(g(x), x)` with `g` writing `x` by reference reads the old `x` on one tier and the
  new one on another. Run the writing call as a statement of its own: `let r = g(x); f(r, x)`.
  LINT030 finds the shape and is on in this tree (`.lint_config`).
- **A struct, tuple, variant or array literal, or a by-value call result, assigned to existing
  storage (a variable, a field or an element) is built directly in that storage - copy what
  the right side reads into locals first when it can reach the target by a route the compiler
  does not trace.** The compiler builds the value in a temporary when the right side names the
  target directly, through a reference loop variable, or through a reference local
  (`let r & = q`). It does not trace a reference parameter the caller bound to the target. A
  struct parameter is passed by reference even without `&`, so
  `def f(var dst : P&; src : P) { dst = P(a = 1, c = src.a) }` called as `f(q, q)` writes `q.a`
  and then reads the new value as `src.a`; a global or a block argument the right side reads
  does the same when the caller passes that storage as `dst`. The compiler traces nothing
  that needs `unsafe`: `q = P(a = 1, c = pq.a)` with `pq = addr(q)` reads the half-written `q`.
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
| `int64(to_int(s))` / `uint64(to_uint(s))`, and the mixed-sign spellings | `to_int64(s, false)` / `to_uint64(s, false)` | LINT017: a 32-bit parse answers `0` once the value overflows 32 bits - the cast asks for range the parse already threw away |
| `int64(get_time_usec(t0))` | `get_time_nsec(t0) / 1000l` | LINT017: the microsecond clock is an `int` that wraps negative past 35 minutes |
| `memcpy(d, s, int(n))` / `arr \|> resize(int(n64))` with a 64-bit `n` | `memcpy(d, s, n)` / `resize(n64)` - the 64-bit overloads exist | LINT018 |
| `int64(length(a) * 4)` - a 32-bit product with a call among the factors | `long_length(a) * 4l` - the product wrapped before the cast | LINT024 |
| `range(int(n64))` / `urange(uint(u64))` | `range64(n64)` / `urange64(u64)` | LINT020. Vector components and `string` index stay 32-bit |
| a 64-bit local whose every use sits under `int(...)` | narrow once at the declaration, or lift the sinks to 64-bit | LINT021 |
| `def f(var why : string)` written on a path but never read | `var why : string&` - a by-value copy's write never reaches the caller | LINT023 |
| bare `resize(need)` on an input-scaled buffer (frames, pixels, vocab) | declare it `@exact_size`; then `reserve`/`ensure_capacity` before every `resize` (or size it through `reserve_resize`-style helpers) | PERF032 - the annotation is a lint contract; the guard panics only when the big input arrives |
| `-const` `-&` `-[]` `-#` `==const` `==&` on a **concrete** cast target | drop the contract | STYLE036: substitution contracts act only while a generic binds - inert on concrete targets |
| `if (x != 1 && x > 0)` / `if (x > 5 && x > 3)` (one `int` variable) | `if (x >= 2)` / `if (x >= 6)` | STYLE045: the `&&`/`\|\|`/`!` tree is evaluated on an interval lattice, so comparisons that *merge* - not merely subsume - collapse. Silent on two-sided ranges, disjoint unions, >1 variable, non-`int`, already-single comparisons |
| `pattern => $ { f(x) }` - a statement-form `match` arm whose block holds one expression | `pattern => f(x)` | STYLE046 (`--fix` rewrites it) |
| `sort(a) $(x, y) { if (x.k != y.k) return x.k < y.k; return x.n < y.n }`, or an `operator <` comparing fields one by one | `sort(a) <\| cmp_by(_.k, _.n)`; `[ordered(k, n)]` on the struct | STYLE047 (`--fix` rewrites it): `daslib/cmp` - `-key` sorts descending |
| `slice(s, i, j)` / `chop(s, i, n)`, or `find`/`rfind`/`starts_with` with an offset, in a loop over an outer string | `peek_data(s) $(d)` and call it on the view | PERF031: each call re-strlens the whole source - O(n^2); every haystack op has a byte-view twin |

For path/filename ops use `fio` helpers (`base_name`/`dir_name`/`path_join`/...) - see `skills/daslang/references/files-and-paths.md`. Never hand-roll `rfind("/")` + slice: misses Windows separators.

**Return the result; do not fill an argument.** A function that hands its answer back
through a `var` parameter puts the caller's state in play at every call site, and a reader has
to open the callee to learn what moved. Return the value - a struct or a named tuple when
there is more than one. The carve-out is performance, and only measured performance: a
caller-owned buffer deliberately reused across calls on a hot path (inference kernels, audio
render callbacks, per-frame GPU/vertex buffers) stays an out-parameter, because returning a
fresh container there allocates per call. **LINT029 checks this and ships OFF** - arm it on a
file you are writing new code in with `options _lint = "LINT029"`, and treat what it says as
"be careful, keep this in mind" rather than a defect: reading a finding and moving on is a
normal outcome, not a suppression to justify. The dead-write half IS a gate - LINT023 is on
everywhere and reports a by-value out-parameter whose write nobody can read.

**Inline literals over temp-var-and-push:** for a short array consumed in one expression write `stack([a, b, c])`, not `var xs : array<T>; xs |> emplace(a); xs |> emplace(b); stack(xs)`. Faster interpreted and easier to read; same for table literals and other bracketed constructors, while it stays readable.

**Minimize `unsafe`:** most `unsafe(reinterpret<T?>)` in macro code exists to strip `const` from raw-pointer field access - fix the root cause by making the function parameter `var`, so field access returns non-const pointers. Reserve `unsafe` for genuinely unsafe operations (pointer arithmetic, `reinterpret` across unrelated types).

**`print` is for user-facing scripts only.** In `tests/`, `daslib/`, `utils/` use `to_log(LOG_INFO|LOG_WARNING|LOG_ERROR)` - level-tagged and filtered by `DAS_LOG_LEVEL` (default `warning`, so `LOG_INFO` lines print only under `DAS_LOG_LEVEL=info`). Canonical example: `utils/detect-dupe/main.das`.

**Complexity/length lint (STYLE037/STYLE038): new code meets both limits from the start.** On a hit in existing code, the suppress-vs-split resolution policy is `skills/style_lint.md` - never force a split on an honest shape.

**Comment hygiene, all languages: `skills/comment_style_hygiene.md` is the rulebook.** No folder arms formatter stripping any more: scaffolding is welcome while you work, and the PR gate HARVESTS the diff's added comments (`skills/internal/make_pr.md`, the Comment harvest row) - renames first, rules and facts into the folder's documents, site-local keepers as `//!` contract one-liners; every surviving `.das` comment answers to the skill's deletion test. For C/C++ and CMake it is no NEW comments, and code a diff moves is new code: a moved block drops its comments. The kept sets, teaching-code boundary, naming and code-shape rules all live in the skill; the `style-hygiene-auditor` agent applies them to every PR's new code (mandatory run in `skills/internal/make_pr.md`, findings persuade rather than block).

## Key Directories

Most layout is obvious from `ls`; the charters of the folders it does not explain are in `ARCHITECTURE.md#folder-charters` - read them before a first task in the tree. Duties on those folders:

- `skills/daslang/` - grammar/stdlib/default changes update it in the same arc. Every example is probe-verified; its `README.md` carries the editing rules
- `daslib/aot_cpp.das` - the AOT C++ emitter lives here, NOT in C++
- `nano/` - a `src/` source that needs an edit to build into `libDaScriptNano` is CARVED upstream, never forked (`nano/ARCHITECTURE.md`); every directory linking it must clear its inherited include dirs, which `nano/REVIEW.das` checks
- `tests/aot/CMakeLists.txt` - register new test directories here for AOT compilation
- `tutorials/<area>/` - never put tutorials in `modules/<X>/tutorial/`
- **Array/dim/vector indexing lives across 5 tiers** - bounds checks, neg-index detection and width-aware bounds usually need parallel edits in all; the files are listed in `ARCHITECTURE.md#indexing-tiers`
- A fix on the fused interpreter path is also run on a Debug build - Debug bypasses the fused permutations, so a fused-path-only fix passes Release CI and trips Debug-ARM
- Bump `LLVM_JIT_CODEGEN_VERSION` in `modules/dasLLVM/daslib/llvm_jit_plan.das` after JIT emitter/ABI changes to invalidate cached `.dll`s (`ARCHITECTURE.md#jit-cache`)

## MCP Server (AI Tool Integration)

The daslang MCP server (`utils/mcp/main.das`) exposes compiler diagnostics, program introspection, and live-reload control. **Prefer MCP tools** over manual compilation and grep - `grep_usage` is parse-aware (tree-sitter), `find_references` resolves cross-module symbols, and `live_*` tools talk to `daslang-live` directly instead of curl. Full tool table (including `detect_duplicates`/`judge_duplicates`/`find_dupe`), live-API caveats, and `.mcp.json` configuration: **`skills/mcp_tools.md`**.

**Fresh worktree/clone has zero daslang MCP tools.** Bootstrap from any existing daslang binary with `daslang utils/mcp/setup.das -- --root <worktree>`, then restart the session in the worktree; mechanics and flags are in `skills/mcp_tools.md`.

**Adding a file under `utils/mcp/` that the server requires? Add it to the `install(FILES ...)` block in `CMakeLists.txt` in the same commit.** Every `.das` reachable from `main.das` has to be installed, or the SDK's server dies at startup on `error[20605] missing prerequisite '<mod>'` while the in-tree server keeps working. `tools/` and `subtools/` are globbed, but the top-level files are listed one by one - that list is the trap. Why the worktree starts empty and why the SDK's server must be self-contained: `ARCHITECTURE.md#mcp-server`.
