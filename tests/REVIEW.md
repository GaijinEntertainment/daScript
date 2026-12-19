# Tests Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `ARCHITECTURE.md`.

**A test of lint suppression or lint configuration, wherever under this folder the diff puts
it, answers to `lint/REVIEW.md`.**

**A test that runs a class carrying a `[metal_kernel]` method or creates any Metal object,
wherever under this folder the diff puts it, answers to `metal/REVIEW.md`.**

**An MSL emitter fixture (a test that compiles a kernel and checks the emitted MSL), wherever
under this folder the diff puts it, answers to `msl/REVIEW.md`.**

**A SPIR-V emitter fixture (a test that asserts on the SPIR-V words a shader compiled to - a `*_spv`
global or what a `*_words` function returns), wherever under this folder the diff puts it, answers
to `spirv/REVIEW.md`.**

**A test that requires a `modules/dasCUDA` module (`require cuda/...`), runs a class carrying a
`[cuda_kernel]` method or calls `with_cuda_context`, or a CUDA C emitter fixture (a test that
compiles a kernel and checks the emitted CUDA C), wherever under this folder the diff puts it,
answers to `cuda/REVIEW.md`.**

**A test that calls `tick_debug_agent`, wherever under this folder the diff puts it, answers to
`debug_agent/REVIEW.md`.**

**A test that asserts on `require` path lookup, module compile order, or files in the default AST
module cache folder (`.cache/daslang/module_cache/`, or the folder `DAS_MODULE_CACHE_DIR` names),
wherever under this folder the diff puts it, answers to `module_cache/REVIEW.md`.**

**A diff that adds to a test, new or existing, an assertion on `require` path lookup, module compile
order or files in the default AST module cache folder puts that test in `module_cache/`, or in the
`utils/<tool>/tests/module_cache/` (repo root) of the tool it tests.**

**A `[test]` without `standalone` that a diff adds goes into the file of its topic (the one API,
feature or output its assertions check) and fence signature (the program-changing `options` its
assertions need, `ARCHITECTURE.md#fence-signature`) in the folder whose files hold its topic's
tests, or, when no folder does, into the uncategorized file of its fence signature in the folder the
diff adds it to (`ARCHITECTURE.md#file-shape`).**

**A diff that adds a program-changing option (`ARCHITECTURE.md#fence-signature`) to an existing
test file moves the tests that do not need it to a file of the file's former fence signature, or
names in the PR body why the whole file takes it, in the same change.**

**A run file (a `.das` file whose name and every directory on whose path do not start with
`_`, other than `REVIEW.das`; `ARCHITECTURE.md#run-file`, `ARCHITECTURE.md#file-classes`) that
a diff creates and that holds a `[test]` holds a topic or fence signature no other file in the
run file's own folder holds, or holds tests that carry `standalone`
(`ARCHITECTURE.md#file-shape`).**

**A diff that adds a `[test]` to one of a folder's uncategorized files, making three or more
tests there on one topic, moves those tests into a category file, new or existing, in the same
change.**

**A `[test]` description that does not state what the test's assertions prove, claims anything they
do not prove, or says the function's name in other words is a defect
(`ARCHITECTURE.md#test-description`).**

**A `[test(standalone = "...")]` reason names one of three things: a declaration of this test
that changes or breaks the other tests compiled into its program, code in another test that
would hide what this test checks, or a test or tool that consumes the file itself as a unit
(`ARCHITECTURE.md#standalone`).** Any other reason sends the test to its topic's file, or - when
it differs from its neighbours only by its `options` - to the `uncategorized_<signature>.das` of
its fence signature.

**A diff that adds a `[test]` that builds an executable or a library or starts a process, or that
changes such a test, its `[test(...)]` line included, or a helper or fixture only it uses, gives it
`timeout = 1200`, the suite default, never a number measured on the author's box
(`ARCHITECTURE.md#test-timeout`).** CI runs several times slower than a workstation, so an estimate
is a flake. `REVIEW.das` finds a missing timeout only in a file under `tests/` (repo root) that
starts the process itself; the reviewer checks the number, every build, and every other process
start.

**A diff that weakens any check of `REVIEW.das` is a defect.**

**A diff that adds or changes a test that creates, writes or deletes a file or directory - itself,
through any function it calls (daslang or C++-bound), or through a program or server it starts,
including under a working directory or project root it passes that program - does it under
`test_temp_dir()` (`dastest/testing_boost`, repo root) or a directory from `create_temp_directory`
(`daslib/fio`, repo root); one anywhere else, the system temp folder `temp_directory()` returns
included, is a defect (`ARCHITECTURE.md#test-writes`).** Two runs of one test file can share the
tree at once, and only those two directories are one run's own. The reviewer checks every write
`REVIEW.das` does not flag.

**A diff that adds or changes a test that starts a daslang child in a working directory outside
`<dir>` - `test_temp_dir()` or a `create_temp_directory` directory - passes the child
`-no-module-cache` or `-module-cache <dir>/...`, or sets its `DAS_MODULE_CACHE_DIR` to a folder in
`<dir>`, when it runs with none of `-aot`, `-compile-only`, `-documentation`, `-ser`, `-deser` and
`--das-wait-debugger`.** Such a child compiles through the front-end module cache. It writes that
cache under its working directory, which two concurrent runs share, when `DAS_MODULE_CACHE_DIR` is
empty: the test runs outside dastest or clears the variable for its child.

**A diff that adds or changes a test that starts a daslang child in a working directory outside
`<dir>` - `test_temp_dir()` or a `create_temp_directory` directory - passes a `-jit` child
`-jit-no-cache` or `-output <dir>/...`, and passes `-jit-no-cache` or `--jit-obj-cache=0` to an
`-exe` build that has `--jit-split-modules`, with `--jit-lto` or without it.** Without them the child
writes its cached DLLs, or the exe's cached objects, under its working directory, which two
concurrent runs share. A `--jit-lto` build fills the same cache on a box with no `clang++` that can
link it.

**A diff that adds or changes a test under `tests/language/` that reads a file by a path built
from `get_das_root()` skips on `get_running_platform_name() == "emscripten"`, or hands
`compile_file` its source with `set_file_source`.** The web lane's das root does not hold the repo
(`ARCHITECTURE.md#web-lane`). `REVIEW.das` reports only a `compile_file` in a file with no
emscripten skip anywhere; the reviewer checks every other read.

**A diff that widens the `dasbind` skip in `.das_test` or drops one of the `[extern]` probe
functions or one of their assertions from
`dasbind/uncategorized_no_aot_rtti_strict_smart_pointers_false.das` is a defect.** This file is the
only check of which register or stack slot an interpreted `[extern]` call puts each argument
in - the JIT never takes that path - so losing that coverage fails no CI job.

**A diff that changes a `.das` file under `tests/` (repo root) that `test_aot` compiles, or a helper
module such a file requires, names in the PR body the run that showed `test_aot` pass on the diff's
head commit: `utils/internal/preflight/main.das` (repo root) run with `--full` or a `--target
run_tests_aot` build, either configured with `DAS_LLVM_DISABLED=OFF`, or a link to a
`.github/workflows/nightly.yml` (repo root) run whose Nightly Tests step passed
(`ARCHITECTURE.md#test-aot`).** `test_aot` compiles what an `AOT_*_FILES` variable of
`aot/CMakeLists.txt` holds after its filters and, for a `DAS_AOT_SUITES` folder with no such
variable, its top-level files, none of them marked `options no_aot` or named `failed_*`, `cant_*` or
`invalid_*`. Per-PR CI does not build it.

**A diff that adds or changes a run file (a `.das` under `tests/` (repo root) with no `_`-prefixed
file or folder name on its path) not named `failed_*`, `cant_*` or `invalid_*` that `test_aot` does
not compile or does not run (`ARCHITECTURE.md#test-aot`) leaves a reason beside what keeps it out -
its `options no_aot`, the `DAS_AOT_SUITES` list, the `AOT_*_FILES` variable in `aot/CMakeLists.txt`
that leaves it out, or the `--use-aot` skip in `.das_test`: what would stop an AOT build compiling
or running the file, or, when nothing would, why an AOT build of it tests nothing.** Without a
stated reason no later diff can tell whether the opt-out is still needed.

**A diff that adds a `[test]` to a file `test_aot` does not compile or does not run checks that the
reason written beside the opt-out holds for that test; a test whose assertions an AOT build would
exercise goes into a file `test_aot` runs instead.**

**A CMake regex match (`MATCHES`, or any `REGEX` form of `list` or `string`) over `.das` paths
that a diff adds or changes never runs on an absolute path: the diff keeps or drops paths with a
`_`-prefixed file or folder name below the tree root through `das_keep_underscore_prefixed` or
`das_drop_underscore_prefixed` (`cmake/das_lane.cmake`, repo root), and makes every other path it
matches relative to `PROJECT_SOURCE_DIR` before matching.** The folder the tree
is checked out under (a runner's `_work`) is not part of the tree, and a match on it empties a test
list with no failure.
