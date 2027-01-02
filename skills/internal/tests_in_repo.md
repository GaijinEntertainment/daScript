# Tests in the daslang repo (repo-only)

Read this alongside `skills/writing_tests.md` when adding or moving tests **inside the
daslang repository**. `writing_tests.md` covers how to write a dastest test anywhere -
that half ships in the SDK. This file is the repo's own harness: AOT registration, the
`tests/.das_test` gating filter, and the deep-engine model-test rules. None of it applies
to a test written against an installed SDK.

## AOT registration (REQUIRED for new test directories)

The full `test_aot` binary runs EVERY test under `tests/` with AOT enabled (`fail_on_no_aot`).
It builds+runs on the NIGHTLY CI cron and in `preflight --full` - per-PR CI only builds and runs the
`tests/language` and `tests/optimization` subset (`test_aot_subset`), so a missing registration
passes PR CI and fails the nightly. Creating a new test directory => register it in
`tests/aot/CMakeLists.txt` - for a plain suite that is one entry in `set(DAS_AOT_SUITES ...)`;
see `skills/internal/aot_testing.md` sec. "Registering a New Test Directory" for the irregular cases -
or the nightly/preflight fails with `error[50101]: AOT link failed`.

If a specific file genuinely can't AOT (emitter bug, a process-spawning or timing test,
interpreted-only by design): put `options no_aot` IN THE FILE. The AOT build silently skips
such files (`tests/aot/CMakeLists.txt`), and the runtime skips AOT linking for the file's own
functions. **It does not skip the modules the file requires**: `test_aot` still runs the file,
and a required module that is not in the AOT set (anything outside `daslib/` and the registered
suites - `utils/watchdog/watchdog.das`, say) fails the link with `error[50101]` on that module's
functions. A test like that is gated off under `--use-aot` by the directory filter below, and
its directory still registers in `DAS_AOT_SUITES` like any other.

## The `tests/.das_test` directory filter - and its root-path caveat

`tests/.das_test` is a daslang script dastest compiles per run; its `can_visit_folder`
pinvoke gates whole directories per mode - e.g. `no_aot/`, `ast/`, `ast_match/` are
skipped under `--use-aot`, module dirs (dasSQLITE, dasPUGIXML...) skip when the
module isn't built in. **The filter is looked up only at the `--test` ROOT path** -
`--test tests` finds and applies it, but `--test tests/flatten` looks for
`tests/flatten/.das_test` (absent) and walks into `no_aot/` unfiltered, producing
false `error[50101]` / JIT failures. For AOT/JIT validation, sweep `--test tests`
(CI's form) or target individual files - never a subtree that contains gated dirs.

## Per-folder sweep gating (`tests/.das_test`)

`tests/.das_test` defines `can_visit_folder(folder_name, result)` - dastest consults it
per subfolder during file collection (only for the `.das_test` at the `--test <root>`
argument; directly naming a child folder bypasses it). It gates folders on module
availability (`dasHV`, `dasSQLITE`, ...) and on sweep mode by scanning argv - `--use-aot`
skips `ast`, `ast_match`, `no_aot`, `jit_tests`, `.cache` and `strudel_device`;
`-jit` skips only `gc` (heap_collect can't see heap
pointers whose only reference is a local in a jitted frame - native-stack locals are
invisible to the collector, so GC-semantics tests are interp-only). Two traps:
a whole-folder JIT/AOT failure usually means a missing entry here, NOT a per-file fix; and
the `jit_cache_all_tests` prewarm target (utils/CMakeLists.txt - local-use only since CI's
isolated-parallel JIT sweep mints the dll cache itself) does NOT consult it - its
`--exclude` list mirrors the skips manually and must be updated in the same change.
Per-function `[no_jit]` is the finer-grained alternative when only some functions in a
kept folder can't JIT - put it on the function whose CODE diverges under JIT, not just the
`[test]` wrapper (JITted callees replace their SimNode bodies, so an interpreted wrapper
still calls jitted workers). Beware Release-blind divergence: memory bugs (double-free,
reuse-after-collect) only trip the Debug memory_model.h assert, so a green local Release
sweep does NOT prove a lifted skip is sound - Debug CI is the oracle.

## Module-owned test homes

Some modules keep their tests inside the module folder, governed by that folder's
`REVIEW.md`: dasImgui tests live under `modules/dasImgui/tests` (never `tests/dasImgui` -
do not create that folder), dasLLAMA's under `modules/dasLLAMA/tests` (see its
`tests/CLAUDE.md`). When adding a test for such a module, put it in the module's own home.

## Deep-engine model tests (dasLLAMA and friends)

Two hard-won rules for tests that drive a deep JIT engine chain (`forward`/`forward_prefill`/
`generate`):

1. **The test file is the program root under dastest**, so `options stack = 524288` in the test
   file DOES apply (the "main-module-only" rule works in your favor). Without it, driving the
   engine directly trips `stack overflow` deep in the module (reported at some engine function's
   entry line).
2. **Keep heavy helpers free of `T?`** - a `T?` param keeps the helper off the JIT (dastest's
   class), so its engine calls run on the interpreter stack. Structure like `test_parity.das`:
   plain private functions do the model work and return values/arrays; the `[test]` run-lambda
   only asserts. A deep-engine test that misses either rule fails the same way: the stack
   overflow above, or the engine on the interpreter stack.

## Structural-proof anchors vs the heuristic inliner

`auto_inline_functions` defaults ON, so a small target function whose only call sits in a
test lambda gets auto-inlined and reaped - and a structural test that inspects its
post-patch body (`compiling_module() |> for_each_function`) finds nothing. Mark such probe
anchors `[never_inline]` (or keep them over the `auto_inline_cost` budget). Calls placed
directly in the `[test]` function body are safe - `[test]` disables the heuristic tier in
the function that carries it - but lambda arms (`t |> run(...) @(...)`) are not.

Two more ways a structural anchor vanishes or hides, neither stopped by `[never_inline]`:

- **Const-fold reaping**: a pure anchor called with constant arguments gets evaluated at
  compile time and reaped as unused - behavior checks then pass on the folded constant
  while the body probe finds nothing. Taint the anchor's input through a mutable global
  (`var g_seed = 1`, written somewhere) so it must survive to runtime.
- **Mangled instance names**: a generic instance lands in the compiling module under
  `` origin`name`hash ``, which the exact-name `for_each_function(mod, name)` lookup
  misses (only the empty name iterates everything). Match by substring over
  `for_each_function("")`, and drop the `(` from body-text checks on calls to it - the
  call site spells the mangled name too.

**The anchor of a loop-unroll or local-forward probe carries only annotations on the two lists in
`src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape`.** Any other annotation - `[test]` and
`[sideeffects]` among them - turns both rewrites off in that function. `[export]` and
`[never_inline]` are both on a list, and `[export]` alone is enough to keep the anchor in the
module. The unroll copies the body once per pass of
a `for` over a constant range, an array literal of constants or a fixed array, when passes times
body statements is at most `loop_unroll_cost` (8 by default). The forward takes a `let` whose
initializer has no side effect and whose one read sits in the next statement, puts the initializer
in place of the read, and drops the `let`. A loop a test needs kept is written
`for [unroll_disable]`; a `let` a test needs kept sits in a file with `options disable_forward`,
with a comment on that line saying which test needs it.

## Shared fixtures and the hyphen trap

Shared test helpers go in a `_<topic>_common.das` module file (e.g.
`tests/linq/_linq_common.das`). A module declared `shared` and any other module of the tree never
have the same name: once a process has loaded the `shared` one, a `require` spelled the same way
that resolves to the other file is a compile error.

A require path cannot contain a hyphen, so a hyphenated tool directory (`utils/detect-dupe/`,
`utils/find-dupe/`) is unreachable by path - those tools keep their `[test]` files *inside*
the directory and require the sibling module by bare name. A test needing a shared fixture
should keep the fixture in its own directory rather than reaching across the tree.

## Where a new test goes: an existing file, else `uncategorized.das`

A new `[test]` never opens a file, under any test root - `tests/`, a tool's suite under
`utils/`, `dastest/tests`, a module's `tests/`. It goes into the category file of its topic
in the folder when one exists, and into the folder's `uncategorized.das` otherwise - every
folder has one. When three tests in `uncategorized.das` belong together, the author of the
third moves them into a category file, new or existing. A file holds at most 100 `[test]`
functions; `uncategorized_2.das` continues a full one. Every `[test]` carries
`description = "..."`, the claim it proves. Two files are the only ones a change may create:
a compile-fail fixture (its `expect <code>[:count]` header speaks for the whole file, so each
expected error is a file of its own, with a `//!` first line stating what must not compile),
and `uncategorized_<option>.das` for a test whose `options` fence it off from the plain
`uncategorized.das` (`tests/ARCHITECTURE.md`, the fence signature section). The gate is the
root's `REVIEW.das` (`daslang tests/REVIEW.das`, `daslang utils/REVIEW.das`,
`daslang dastest/tests/REVIEW.das`, `daslang modules/<module>/tests/REVIEW.das` for dasLLVM,
dasVulkan, dasImgui and dasLLAMA, `daslang modules/REVIEW.das` for the module test folders with no
checklist of their own, `daslang examples/games/REVIEW.das`; `tests/REVIEW.das -- --root
<folder>` scans one folder). No index of the tests is kept in the tree: a test's `description`
is read in its file and under its `--- FAIL` line, and `daslang
utils/internal/test-audit/main.das -- --root <folder>` prints how a tree packs.

## Running the repo suite

- Single file: `bin/Release/daslang.exe dastest/dastest.das -- --test tests/linq/test_linq_aggregation.das`
- Directory: `bin/Release/daslang.exe dastest/dastest.das -- --test tests/linq/`
- All tests: `bin/Release/daslang.exe dastest/dastest.das -- --test tests/`

Sweep the whole `tests` root for AOT/JIT validation, per the root-path caveat above.

## The dasSpirv emitter suite (`tests/spirv`)

`tests/spirv` is the SPIR-V emitter's own gate: every fixture compiles a shader and asserts on
the emitted words, `tests/spirv/uncategorized.das` holds the emitted opcode set equal to the declared set in
both directions, and every blob is validated with `spirv-val` where the box resolves one - a cell
prints `spirv-val not found locally; skipping` otherwise, and no CI lane resolves it. The run
`modules/dasSpirv/REVIEW.md` owes, on a box with the Vulkan SDK on `PATH`:

```
bin/Release/daslang.exe dastest/dastest.das -- --test tests/spirv --cov-path spirv.lcov --isolated-mode
```

Green is: every cell passing, the census equal both ways, every blob `spirv-val`-clean, no
`GC APP LEAK`; `spirv.lcov` is the emitter's dispatch coverage. Two checks stand outside the suite.
A disassembly diff: dump an emitted module through `spirv_dis` (the emitter's symbolic
disassembler, `modules/dasSpirv/spirv/spirv_dis.das`) and diff it against the external
`spirv-dis` as ground truth. The real-driver gate: `modules/dasVulkan`'s integration suite under
lavapipe and on a local GPU, where the words are shown to compute.
